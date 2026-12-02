// SPDX-License-Identifier: GPL-3.0-only
//
//  AnnotatingPDFView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import PDFKit
import SwiftUI

enum Markup { case highlight, underline, strikethrough }
enum Tool: String { case highlight, note, pen }

/// a note held by the mouse. it is a click until it moves.
struct NoteDrag {
    let note: PDFAnnotation
    let page: PDFPage
    /// where it was grabbed, in page and in view space
    let start: NSPoint
    let grabbed: NSPoint
    var offset: CGSize?
}

/// a `PDFView` that creates, edits and deletes annotations.
final class AnnotatingPDFView: PDFView, NSPopoverDelegate, PDFPageOverlayViewProvider {
    private static let inkWidth = 2.0
    private static let shadeWidth = 12.0

    let file: PDFFile
    var tool: Tool? {
        didSet {
            guard tool != oldValue else { return }
            // text already selected is marked as the highlighter is picked up
            if tool == .highlight, currentSelection?.string?.isEmpty == false { mark(.highlight) }
            onTool(tool)
        }
    }
    var onTool: (Tool?) -> Void = { _ in }
    /// the colour new highlights take.
    var shade = NoteColor.yellow
    var onLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private let links = LinkDelegate()

    private var stroke: (page: PDFPage, points: [NSPoint], preview: PDFAnnotation?)?
    /// where a highlighter drag over text began
    private var textDrag: (page: PDFPage, point: NSPoint)?
    private var popover: NSPopover?
    private(set) var noteDrag: NoteDrag?
    /// a minimized note under the pointer, shown while it stays there
    private(set) var peeked: PDFAnnotation? {
        didSet { if peeked !== oldValue { redrawNotes() } }
    }
    /// where the note tool was pressed; the note appears on release
    private var placing: (page: PDFPage, point: NSPoint)?
    private let overlays = NSHashTable<NoteOverlay>.weakObjects()

    init(file: PDFFile) {
        self.file = file
        super.init(frame: .zero)
        // before the document, or the first pages get no overlay
        pageOverlayViewProvider = self
        document = file.document
        links.view = self
        delegate = links
        file.views.add(self)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // the window answers these with its own history, so take them first
    @objc func undo(_ sender: Any?) { file.undo.undo() }
    @objc func redo(_ sender: Any?) { file.undo.redo() }

    // MARK: - creating

    func mark(_ markup: Markup) {
        guard file.canAnnotate, let selection = currentSelection else { return NSSound.beep() }
        let lines = selection.selectionsByLine()
        let pages: [(page: PDFPage, rects: [CGRect])] = selection.pages.compactMap { page in
            let rects = lines.filter { $0.pages.contains(page) }
                .map { $0.bounds(for: page) }
                .filter { !$0.isEmpty }
            return rects.isEmpty ? nil : (page, rects)
        }
        guard !pages.isEmpty else { return NSSound.beep() }
        switch markup {
        case .highlight:
            toggleHighlight(pages)
        case .underline, .strikethrough:
            let underline = markup == .underline
            file.apply(adding: pages.map {
                (quads(underline ? .underline : .strikeOut, .systemRed, $0.rects), $0.page)
            }, name: underline ? "Underline" : "Strikethrough")
        }
        clearSelection()
    }

    /// unmarks text that is all highlighted already, otherwise highlights all of it.
    private func toggleHighlight(_ pages: [(page: PDFPage, rects: [CGRect])]) {
        let erasing = pages.allSatisfy { page, rects in
            Lines.subtract(highlights(on: page).flatMap(lineRects), from: rects).isEmpty
        }
        var removing: [(PDFAnnotation, PDFPage)] = []
        var adding: [(PDFAnnotation, PDFPage)] = []
        for (page, rects) in pages {
            // cut the selection out of what is there, so highlights never stack
            for old in highlights(on: page) {
                let before = lineRects(old)
                let left = Lines.subtract(rects, from: before)
                guard left != before else { continue }
                removing.append((old, page))
                guard !left.isEmpty else { continue }
                let rest = quads(.highlight, old.color, left)
                rest.contents = old.contents
                adding.append((rest, page))
            }
            if !erasing { adding.append((quads(.highlight, shade.color, rects), page)) }
        }
        file.apply(removing: removing, adding: adding, name: erasing ? "Remove Highlight" : "Highlight")
    }

    private func highlights(on page: PDFPage) -> [PDFAnnotation] {
        page.annotations.filter { $0.type == "Highlight" }
    }

    /// the highlighted rectangles in page space.
    private func lineRects(_ annotation: PDFAnnotation) -> [CGRect] {
        let origin = annotation.bounds.origin
        let points = (annotation.quadrilateralPoints ?? []).map(\.pointValue)
        guard points.count >= 4 else { return [annotation.bounds] }
        return stride(from: 0, to: points.count - 3, by: 4).map { start in
            let xs = points[start..<start + 4].map(\.x), ys = points[start..<start + 4].map(\.y)
            return CGRect(x: origin.x + xs.min()!, y: origin.y + ys.min()!,
                          width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
    }

    /// one annotation with a quad for each line.
    private func quads(_ type: PDFAnnotationSubtype, _ color: NSColor, _ rects: [CGRect]) -> PDFAnnotation {
        let bounds = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
        annotation.color = color
        annotation.quadrilateralPoints = rects.flatMap { rect in
            let r = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            return [NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY),
                    NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY)]
        }.map { NSValue(point: $0) }
        return annotation
    }

    private func addNote(at point: NSPoint, on page: PDFPage) {
        let note = PDFAnnotation(bounds: NSRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24),
                                 forType: .text, withProperties: nil)
        note.color = NoteColor.preferred.color
        file.apply(adding: [(note, page)], name: "Note")
        edit(note, on: page)
    }

    /// a pen line, or with the highlighter picked up, a see-through shade.
    private func ink(_ points: [NSPoint]) -> PDFAnnotation {
        let shade = tool == .highlight
        let width = shade ? Self.shadeWidth : Self.inkWidth
        let box = NSBezierPath()
        box.move(to: points[0])
        points.dropFirst().forEach(box.line)
        let bounds = box.bounds.insetBy(dx: -width, dy: -width)
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = shade
            ? self.shade.color.withAlphaComponent(PDFAnnotation.shadeAlpha) : .systemRed
        if shade { annotation.isShade = true }
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        annotation.add(PDFFile.path(points.map { NSPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) },
                                    width: width))
        return annotation
    }

    // MARK: - revision

    /// highlighted text and sticky notes, page by page and top to bottom.
    func excerpts() -> [Revision.Excerpt] {
        guard let document else { return [] }
        return (0..<document.pageCount).compactMap { document.page(at: $0) }.flatMap { page in
            page.annotations.sorted { $0.bounds.maxY > $1.bounds.maxY }.compactMap { mark in
                let label = page.label ?? "\(document.index(for: page) + 1)"
                switch mark.type {
                case "Highlight":
                    let words = lineRects(mark).compactMap { page.selection(for: $0)?.string }
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    return words.isEmpty ? nil : Revision.Excerpt(page: label, quote: words.joined(separator: " "),
                                                                  note: mark.contents)
                case "Text":
                    return mark.contents?.isEmpty == false ? Revision.Excerpt(page: label, note: mark.contents) : nil
                default:
                    return nil
                }
            }
        }
    }

    // MARK: - notes

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let overlay = NoteOverlay(page: page, view: self)
        overlays.add(overlay)
        return overlay
    }

    func redrawNotes() {
        overlays.allObjects.forEach { $0.needsDisplay = true }
    }

    /// a changed copy replaces the note, so the change can be undone and saved.
    @discardableResult
    private func change(_ note: PDFAnnotation, on page: PDFPage, name: String,
                        _ edit: (PDFAnnotation) -> Void) -> PDFAnnotation {
        guard let copy = PDFFile.annotation(file.mark(note, page)) else { return note }
        edit(copy)
        file.apply(removing: [(note, page)], adding: [(copy, page)], name: name)
        return copy
    }

    @discardableResult
    private func setMinimized(_ minimized: Bool, _ note: PDFAnnotation, on page: PDFPage) -> PDFAnnotation {
        change(note, on: page, name: minimized ? "Minimize Note" : "Show Note") { $0.isMinimized = minimized }
    }

    private func edit(_ note: PDFAnnotation, on page: PDFPage) {
        popover?.close()
        var current = note
        var replaced = false
        let editor = NoteEditor(text: note.contents ?? "", shown: !note.isMinimized,
                                shade: NoteColor.allCases.first { $0.matches(note.color) }) { [weak self] text in
            guard let self else { return }
            // the first keystroke swaps in a copy, so one undo restores the old text.
            // a save in between makes the copy part of the file, so swap again.
            if !replaced || !file.isPending(current), let copy = PDFFile.annotation(file.mark(current, page)) {
                file.apply(removing: [(current, page)], adding: [(copy, page)], name: "Edit Note")
                current = copy
                replaced = true
            }
            current.contents = text
            file.refresh([page])
            file.persist()
        } show: { [weak self] shown in
            guard let self else { return }
            current = setMinimized(!shown, current, on: page)
            replaced = true
        } paint: { [weak self] shade in
            guard let self else { return }
            shade.remember()
            current = change(current, on: page, name: "Note Color") { $0.color = shade.color }
            replaced = true
        } delete: { [weak self] in
            self?.popover?.close()
            self?.file.apply(removing: [(current, page)], name: "Delete Note")
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: editor)
        popover.delegate = self
        var anchor = NoteBubble(note, on: page)?.frame ?? note.bounds
        // clear of the card at its widest, so it can be seen filling up
        if !note.isMinimized { anchor.size.width = max(anchor.width, NoteBubble.widest) }
        popover.show(relativeTo: convert(anchor, from: page), of: self, preferredEdge: .maxX)
        self.popover = popover
        takeKeyboard(popover)
    }

    /// swiftui's own focus is unreliable in a popover, so hand the text box the keyboard here.
    private func takeKeyboard(_ popover: NSPopover, tries: Int = 10) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard let self, popover === self.popover else { return }
            let content = popover.contentViewController?.view
            guard let window = content?.window, let text = content?.firstTextView else {
                // swiftui builds the text box a moment after the popover appears
                if tries > 1 { takeKeyboard(popover, tries: tries - 1) }
                return
            }
            window.makeKey()
            window.makeFirstResponder(text)
            text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === popover { popover = nil }
    }

    // MARK: - mouse

    private func location(_ event: NSEvent) -> (point: NSPoint, page: PDFPage)? {
        location(convert(event.locationInWindow, from: nil))
    }

    private func location(_ point: NSPoint) -> (point: NSPoint, page: PDFPage)? {
        guard let page = page(for: point, nearest: false) else { return nil }
        return (convert(point, to: page), page)
    }

    /// the topmost note under the pointer, by its card or its icon. cards cover other marks.
    private func note(at point: NSPoint) -> (PDFAnnotation, PDFPage)? {
        guard let (point, page) = location(point),
              let found = page.annotations.last(where: {
                  guard $0.type == "Text" else { return false }
                  let card = NoteBubble($0, on: page, peeking: $0 === peeked)
                  return $0.bounds.contains(point) || card?.frame.contains(point) == true
              })
        else { return nil }
        return (found, page)
    }

    private func annotation(at point: NSPoint) -> (PDFAnnotation, PDFPage)? {
        guard file.canAnnotate else { return nil }
        if let note = note(at: point) { return note }
        guard let (point, page) = location(point),
              let found = page.annotations.last(where: {
                  PDFFile.editable.contains($0.type ?? "") && $0.bounds.contains(point)
              })
        else { return nil }
        return (found, page)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let note = note(at: convert(event.locationInWindow, from: nil))?.0
        peeked = note?.isMinimized == true ? note : nil
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        peeked = nil
    }

    /// pdfkit's inner views take the mouse; claim it only when there is something to do.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, !(hit is NSScroller), let event = NSApp.currentEvent else { return hit }
        let local = convert(point, from: superview)
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control), .rightMouseDown:
            return annotation(at: local) == nil ? hit : self
        case .leftMouseDown:
            return tool != nil || annotation(at: local)?.0.type == "Text" ? self : hit
        default:
            return hit
        }
    }

    private func isText(_ point: NSPoint, on page: PDFPage) -> Bool {
        // pdfkit answers with the nearest line however far it is, so check we are on it.
        // it also misses the very edge of a line, so ask a little to each side too.
        [0, 4, -4].contains { (offset: CGFloat) in
            let line = page.selectionForLine(at: NSPoint(x: point.x + offset, y: point.y))
            return line?.bounds(for: page).insetBy(dx: -2, dy: -2).contains(point) == true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // a tool takes the click from pdfkit, so take the keyboard too, for undo and escape
        if tool != nil { window?.makeFirstResponder(documentView) }
        if tool == .highlight, let (start, page) = location(event) {
            clearSelection()
            if isText(start, on: page) {
                textDrag = (page, start)
            } else {
                stroke = (page, [start], nil)
            }
        } else if tool == .pen, let (start, page) = location(event) {
            stroke = (page, [start], nil)
        } else if tool == .note, let (start, page) = location(event) {
            placing = (page, start)
        } else if tool == nil, let (note, page) = annotation(at: point), note.type == "Text" {
            noteDrag = NoteDrag(note: note, page: page, start: convert(point, to: page), grabbed: point)
        } else {
            super.mouseDown(with: event)
        }
    }

    /// how far the note may go: it stays on its page.
    private func offset(_ drag: NoteDrag, to point: NSPoint) -> CGSize {
        let end = convert(point, to: drag.page)
        let box = drag.page.bounds(for: .cropBox)
        let icon = drag.note.bounds
        return CGSize(
            width: min(max(end.x - drag.start.x, box.minX - icon.minX), box.maxX - icon.maxX),
            height: min(max(end.y - drag.start.y, box.minY - icon.minY), box.maxY - icon.maxY))
    }

    override func mouseDragged(with event: NSEvent) {
        if var drag = noteDrag {
            let point = convert(event.locationInWindow, from: nil)
            // a shaky click is not a move
            guard drag.offset != nil || hypot(point.x - drag.grabbed.x, point.y - drag.grabbed.y) > 3 else { return }
            documentView?.autoscroll(with: event)
            drag.offset = offset(drag, to: point)
            noteDrag = drag
            return redrawNotes()
        }
        if placing != nil { return }
        if let textDrag {
            documentView?.autoscroll(with: event)
            let point = convert(event.locationInWindow, from: nil)
            guard let page = page(for: point, nearest: true) else { return }
            let selection = document?.selection(from: textDrag.page, at: textDrag.point,
                                                to: page, at: convert(point, to: page))
            return setCurrentSelection(selection, animate: false)
        }
        guard var stroke else { return super.mouseDragged(with: event) }
        // stays on the page it started on
        stroke.points.append(convert(convert(event.locationInWindow, from: nil), to: stroke.page))
        if let preview = stroke.preview { stroke.page.removeAnnotation(preview) }
        let preview = ink(stroke.points)
        stroke.page.addAnnotation(preview)
        stroke.preview = preview
        self.stroke = stroke
        file.refresh([stroke.page])
    }

    override func mouseUp(with event: NSEvent) {
        // the editor opens on release, so the release can't take the keyboard back from it
        if let (page, point) = placing {
            placing = nil
            tool = nil
            return addNote(at: point, on: page)
        }
        if let drag = noteDrag {
            noteDrag = nil
            peeked = nil
            if let offset = drag.offset {
                change(drag.note, on: drag.page, name: "Move Note") {
                    $0.bounds = $0.bounds.offsetBy(dx: offset.width, dy: offset.height)
                }
            } else {
                edit(drag.note, on: drag.page)
            }
            return
        }
        if textDrag != nil {
            textDrag = nil
            if currentSelection?.string?.isEmpty == false { mark(.highlight) }
            return
        }
        guard let stroke else { return super.mouseUp(with: event) }
        self.stroke = nil
        if let preview = stroke.preview {
            stroke.page.removeAnnotation(preview)
            file.apply(adding: [(ink(stroke.points), stroke.page)], name: tool == .highlight ? "Highlighter" : "Drawing")
        }
    }

    override func cancelOperation(_ sender: Any?) {
        tool = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let (found, page) = annotation(at: convert(event.locationInWindow, from: nil)) else {
            return super.menu(for: event)
        }
        let menu = NSMenu()
        if found.type == "Text" {
            menu.addItem(ActionItem("Edit Note…") { [weak self] in self?.edit(found, on: page) })
            menu.addItem(ActionItem(found.isMinimized ? "Always Show Note" : "Minimize Note") { [weak self] in
                self?.setMinimized(!found.isMinimized, found, on: page)
            })
        }
        menu.addItem(ActionItem("Delete Annotation") { [weak self] in
            self?.file.apply(removing: [(found, page)], name: "Delete Annotation")
        })
        return menu
    }
}

private extension NSView {
    var firstTextView: NSTextView? {
        self as? NSTextView ?? subviews.lazy.compactMap(\.firstTextView).first
    }
}

/// apart from the view: pdfkit recurses without end when a view is its own delegate.
private final class LinkDelegate: NSObject, PDFViewDelegate {
    weak var view: AnnotatingPDFView?

    // answering this stops pdfkit opening the link itself
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        guard let view else { return }
        follow(url, web: view.onLink)
    }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

private struct NoteEditor: View {
    @State var text: String
    @State var shown: Bool
    @State var shade: NoteColor?
    let changed: (String) -> Void
    let show: (Bool) -> Void
    let paint: (NoteColor) -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .trailing) {
            HStack(spacing: 8) {
                ForEach(NoteColor.allCases, id: \.self) { option in
                    Button {
                        shade = option
                        paint(option)
                    } label: {
                        Circle()
                            .fill(Color(nsColor: option.color))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.primary, lineWidth: shade == option ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .help(option.rawValue)
                    .accessibilityLabel(option.rawValue)
                    .accessibilityAddTraits(shade == option ? .isSelected : [])
                }
                Spacer()
            }
            .frame(width: 220)
            TextEditor(text: $text)
                .frame(width: 220, height: 110)
                .accessibilityLabel("Note text")
            HStack {
                Toggle("Show on page", isOn: $shown)
                    .fixedSize()
                Spacer()
                Button("Delete Note", role: .destructive, action: delete)
            }
            .frame(width: 220)
        }
        .padding(8)
        .onChange(of: text) { changed(text) }
        .onChange(of: shown) { show(shown) }
    }
}
