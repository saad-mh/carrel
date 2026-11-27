// SPDX-License-Identifier: GPL-3.0-only
//
//  AnnotatingPDFView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import PDFKit
import SwiftUI

enum Markup { case highlight, underline, strikethrough }
enum Tool { case note, pen }

/// a `PDFView` that creates, edits and deletes annotations.
final class AnnotatingPDFView: PDFView, NSPopoverDelegate {
    private static let inkWidth = 2.0

    let file: PDFFile
    var tool: Tool? {
        didSet { if tool != oldValue { onTool(tool) } }
    }
    var onTool: (Tool?) -> Void = { _ in }

    private var stroke: (page: PDFPage, points: [NSPoint], preview: PDFAnnotation?)?
    private var popover: NSPopover?

    init(file: PDFFile) {
        self.file = file
        super.init(frame: .zero)
        document = file.document
        file.views.add(self)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // the window answers these with its own history, so take them first
    @objc func undo(_ sender: Any?) { file.undo.undo() }
    @objc func redo(_ sender: Any?) { file.undo.redo() }

    // MARK: - creating

    func mark(_ markup: Markup) {
        guard file.canAnnotate, let selection = currentSelection else { return NSSound.beep() }
        let (type, color, name): (PDFAnnotationSubtype, NSColor, String) = switch markup {
        case .highlight: (.highlight, .systemYellow, "Highlight")
        case .underline: (.underline, .systemRed, "Underline")
        case .strikethrough: (.strikeOut, .systemRed, "Strikethrough")
        }
        let lines = selection.selectionsByLine()
        // one annotation per page, with a quad for each line
        let added: [(PDFAnnotation, PDFPage)] = selection.pages.compactMap { page in
            let rects = lines.filter { $0.pages.contains(page) }
                .map { $0.bounds(for: page) }
                .filter { !$0.isEmpty }
            guard let first = rects.first else { return nil }
            let bounds = rects.dropFirst().reduce(first) { $0.union($1) }
            let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
            annotation.color = color
            annotation.quadrilateralPoints = rects.flatMap { rect in
                let r = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                return [NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY),
                        NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY)]
            }.map { NSValue(point: $0) }
            return (annotation, page)
        }
        guard !added.isEmpty else { return NSSound.beep() }
        file.apply(adding: added, name: name)
        clearSelection()
    }

    private func addNote(at point: NSPoint, on page: PDFPage) {
        let note = PDFAnnotation(bounds: NSRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24),
                                 forType: .text, withProperties: nil)
        note.color = .systemYellow
        file.apply(adding: [(note, page)], name: "Note")
        edit(note, on: page)
    }

    private func ink(_ points: [NSPoint]) -> PDFAnnotation {
        let box = NSBezierPath()
        box.move(to: points[0])
        points.dropFirst().forEach(box.line)
        let bounds = box.bounds.insetBy(dx: -Self.inkWidth, dy: -Self.inkWidth)
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = .systemRed
        let border = PDFBorder()
        border.lineWidth = Self.inkWidth
        annotation.border = border
        annotation.add(PDFFile.path(points.map { NSPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) },
                                    width: Self.inkWidth))
        return annotation
    }

    // MARK: - notes

    // pdfkit calls this off the main thread, whatever its header says: hence the one
    // isolation warning on `super`. marking it main actor would hide a trap in swift 6.
    nonisolated override func draw(_ page: PDFPage, to context: CGContext) {
        super.draw(page, to: context)
        context.saveGState()
        page.transform(context, for: .cropBox)
        page.annotations.compactMap { NoteBubble($0, on: page) }.forEach { $0.draw(in: context) }
        context.restoreGState()
    }

    /// a copy replaces the note, so the change can be undone and saved.
    @discardableResult
    private func setMinimized(_ minimized: Bool, _ note: PDFAnnotation, on page: PDFPage) -> PDFAnnotation {
        guard let copy = PDFFile.annotation(file.mark(note, page)) else { return note }
        copy.isMinimized = minimized
        file.apply(removing: [(note, page)], adding: [(copy, page)],
                   name: minimized ? "Minimize Note" : "Show Note")
        return copy
    }

    private func edit(_ note: PDFAnnotation, on page: PDFPage) {
        popover?.close()
        var current = note
        var replaced = false
        let editor = NoteEditor(text: note.contents ?? "", shown: !note.isMinimized) { [weak self] text in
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
        } delete: { [weak self] in
            self?.popover?.close()
            self?.file.apply(removing: [(current, page)], name: "Delete Note")
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: editor)
        popover.delegate = self
        popover.show(relativeTo: convert(note.bounds, from: page), of: self, preferredEdge: .maxX)
        self.popover = popover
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

    private func annotation(at point: NSPoint) -> (PDFAnnotation, PDFPage)? {
        guard file.canAnnotate, let (point, page) = location(point),
              let found = page.annotations.last(where: {
                  PDFFile.editable.contains($0.type ?? "")
                      && ($0.bounds.contains(point) || NoteBubble($0, on: page)?.frame.contains(point) == true)
              })
        else { return nil }
        return (found, page)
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

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if tool == .pen, let (start, page) = location(event) {
            stroke = (page, [start], nil)
        } else if tool == .note, let (start, page) = location(event) {
            tool = nil
            addNote(at: start, on: page)
        } else if tool == nil, let (note, page) = annotation(at: point), note.type == "Text" {
            edit(note, on: page)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard var stroke else { return super.mouseDragged(with: event) }
        // stays on the page it started on
        stroke.points.append(convert(convert(event.locationInWindow, from: nil), to: stroke.page))
        if let preview = stroke.preview { stroke.page.removeAnnotation(preview) }
        let preview = ink(stroke.points)
        stroke.page.addAnnotation(preview)
        stroke.preview = preview
        self.stroke = stroke
        file.refresh([stroke.page], notes: false)
    }

    override func mouseUp(with event: NSEvent) {
        guard let stroke else { return super.mouseUp(with: event) }
        self.stroke = nil
        if let preview = stroke.preview {
            stroke.page.removeAnnotation(preview)
            file.apply(adding: [(ink(stroke.points), stroke.page)], name: "Drawing")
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
    let changed: (String) -> Void
    let show: (Bool) -> Void
    let delete: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .trailing) {
            TextEditor(text: $text)
                .focused($focused)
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
        .onAppear { focused = true }
    }
}
