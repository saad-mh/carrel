// SPDX-License-Identifier: GPL-3.0-only
//
//  PDFFile.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import Observation
import PDFKit

/// one open pdf and its unsaved annotations, shared by every pane showing it,
/// so two tabs on a file can't overwrite each other's marks.
@Observable
final class PDFFile {
    static let editable: Set<String> = ["Highlight", "Underline", "StrikeOut", "Text", "Ink"]

    let url: URL
    private(set) var isDirty = false

    @ObservationIgnored let document: PDFDocument
    @ObservationIgnored let undo = UndoManager()
    @ObservationIgnored let views = NSHashTable<PDFView>.weakObjects()
    @ObservationIgnored var onChange: (PDFFile) -> Void = { _ in }
    /// rewriting would break the signature or drop the password, so only copies are saved.
    @ObservationIgnored let protected: Bool

    @ObservationIgnored private let store: PDFStore
    /// hash of the file on disk that the changes below apply to.
    @ObservationIgnored private var base: String
    @ObservationIgnored private var added: [PDFAnnotation] = []
    @ObservationIgnored private var removed: [(annotation: PDFAnnotation, ref: MarkRef)] = []
    @ObservationIgnored private var warned = false

    init?(url: URL, store: PDFStore) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let document = PDFDocument(data: data) else { return nil }
        self.url = url
        self.document = document
        self.store = store
        base = PDFStore.hash(data)
        protected = document.isEncrypted || PDFStore.isSigned(data)
        if let draft = store.draft(for: base) { restore(draft) }
    }

    var canAnnotate: Bool { !document.isLocked && document.allowsCommenting }
    var originalBackup: URL? { store.original(for: base) }

    // MARK: - editing

    /// true while the annotation is only in the draft, so changing it in place is kept.
    func isPending(_ annotation: PDFAnnotation) -> Bool { added.contains { $0 === annotation } }

    /// every edit goes through here, so undo, redo and the draft stay in step.
    func apply(removing: [(PDFAnnotation, PDFPage)] = [], adding: [(PDFAnnotation, PDFPage)] = [],
               name: String) {
        for (annotation, page) in removing {
            if let index = added.firstIndex(where: { $0 === annotation }) {
                added.remove(at: index)
            } else {
                removed.append((annotation, ref(annotation, page)))
            }
            if let popup = annotation.popup { page.removeAnnotation(popup) }
            page.removeAnnotation(annotation)
        }
        for (annotation, page) in adding {
            page.addAnnotation(annotation)
            if let index = removed.firstIndex(where: { $0.annotation === annotation }) {
                removed.remove(at: index)
            } else {
                added.append(annotation)
            }
        }
        undo.registerUndo(withTarget: self) { file in
            MainActor.assumeIsolated { file.apply(removing: adding, adding: removing, name: name) }
        }
        undo.setActionName(name)
        refresh((removing + adding).map(\.1))
        persist()
    }

    func refresh(_ pages: [PDFPage], notes: Bool = true) {
        for view in views.allObjects {
            pages.forEach(view.annotationsChanged)
            // note bubbles are page drawing, which pdfkit only repeats when the view is dirty
            if notes { view.needsDisplay = true }
        }
    }

    /// writes the draft, so a forced quit loses nothing.
    func persist() {
        let draft = Draft(added: added.compactMap { annotation in annotation.page.map { mark(annotation, $0) } },
                          removed: removed.map(\.ref))
        isDirty = !draft.isEmpty
        do {
            try store.setDraft(draft, for: base)
        } catch {
            NSLog("carrel: draft not saved: \(error.localizedDescription)")
            if !warned {
                warned = true
                NSAlert(error: error).runModal()
            }
        }
        onChange(self)
    }

    // MARK: - saving

    func save() throws {
        guard let data = document.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        let old = base
        base = try store.save(data, to: url, replacing: old)
        added = []
        removed = []
        isDirty = false
        try? store.setDraft(Draft(), for: old)
        onChange(self)
    }

    func saveCopy(to destination: URL) throws {
        guard let data = document.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: destination, options: .atomic)
    }

    func discard() {
        try? store.setDraft(Draft(), for: base)
    }

    func revert() throws {
        try store.revert(url)
        discard()
    }

    func deleteOriginal() throws {
        try store.deleteOriginal(for: base)
    }

    // MARK: - plain values

    private func restore(_ draft: Draft) {
        for ref in draft.removed {
            guard let page = document.page(at: ref.page),
                  let annotation = page.annotations.first(where: { self.ref($0, page).matches(ref) })
            else { continue }
            page.removeAnnotation(annotation)
            removed.append((annotation, ref))
        }
        for mark in draft.added {
            guard let page = document.page(at: mark.page), let annotation = Self.annotation(mark) else { continue }
            page.addAnnotation(annotation)
            added.append(annotation)
        }
        isDirty = !added.isEmpty || !removed.isEmpty
    }

    private func ref(_ annotation: PDFAnnotation, _ page: PDFPage) -> MarkRef {
        let bounds = annotation.bounds
        return MarkRef(page: document.index(for: page), type: annotation.type ?? "",
                       bounds: [bounds.minX, bounds.minY, bounds.width, bounds.height])
    }

    func mark(_ annotation: PDFAnnotation, _ page: PDFPage) -> Mark {
        let ref = ref(annotation, page)
        let color = annotation.color.usingColorSpace(.sRGB) ?? .yellow
        return Mark(
            page: ref.page, type: ref.type, bounds: ref.bounds,
            color: [color.redComponent, color.greenComponent, color.blueComponent,
                    annotation.isShade ? PDFAnnotation.shadeAlpha : color.alphaComponent],
            quads: (annotation.quadrilateralPoints ?? []).flatMap { [$0.pointValue.x, $0.pointValue.y] },
            strokes: (annotation.paths ?? []).map { Self.points($0) },
            lineWidth: Double(annotation.border?.lineWidth ?? 1),
            text: annotation.contents, author: annotation.userName,
            minimized: annotation.isMinimized ? true : nil, shade: annotation.isShade ? true : nil)
    }

    static func annotation(_ mark: Mark) -> PDFAnnotation? {
        guard mark.bounds.count == 4, mark.color.count == 4, editable.contains(mark.type) else { return nil }
        let bounds = CGRect(x: mark.bounds[0], y: mark.bounds[1], width: mark.bounds[2], height: mark.bounds[3])
        let type = PDFAnnotationSubtype(rawValue: "/" + mark.type)
        let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
        annotation.color = NSColor(srgbRed: mark.color[0], green: mark.color[1],
                                   blue: mark.color[2], alpha: mark.color[3])
        func pairs(_ values: [Double]) -> [NSPoint] {
            stride(from: 0, to: values.count - 1, by: 2).map { NSPoint(x: values[$0], y: values[$0 + 1]) }
        }
        if !mark.quads.isEmpty { annotation.quadrilateralPoints = pairs(mark.quads).map { NSValue(point: $0) } }
        if mark.type == "Ink" {
            let border = PDFBorder()
            border.lineWidth = mark.lineWidth
            annotation.border = border
            for stroke in mark.strokes { annotation.add(path(pairs(stroke), width: mark.lineWidth)) }
        }
        annotation.contents = mark.text
        if let author = mark.author { annotation.userName = author }
        if mark.minimized == true { annotation.isMinimized = true }
        if mark.shade == true { annotation.isShade = true }
        return annotation
    }

    static func path(_ points: [NSPoint], width: Double) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        if let first = points.first { path.move(to: first) }
        points.dropFirst().forEach(path.line)
        return path
    }

    private static func points(_ path: NSBezierPath) -> [Double] {
        let flat = path.flattened
        var points = [NSPoint](repeating: .zero, count: 3)
        return (0..<flat.elementCount).flatMap { index -> [Double] in
            guard flat.element(at: index, associatedPoints: &points) != .closePath else { return [] }
            return [points[0].x, points[0].y]
        }
    }
}
