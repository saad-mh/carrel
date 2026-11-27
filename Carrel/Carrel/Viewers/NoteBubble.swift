// SPDX-License-Identifier: GPL-3.0-only
//
//  NoteBubble.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import PDFKit

extension PDFAnnotation {
    private static let minimizedKey = PDFAnnotationKey(rawValue: "/CarrelMinimized")

    private static let shadeKey = PDFAnnotationKey(rawValue: "/CarrelShade")
    static let shadeAlpha = 0.4

    /// a freehand highlighter stroke. pdfkit reads its colour back as solid, so it is marked.
    var isShade: Bool {
        get { value(forAnnotationKey: Self.shadeKey) as? Bool ?? false }
        set { setValue(newValue, forAnnotationKey: Self.shadeKey) }
    }

    /// kept in the pdf, so the choice follows the file.
    var isMinimized: Bool {
        get { value(forAnnotationKey: Self.minimizedKey) as? Bool ?? false }
        set { setValue(newValue, forAnnotationKey: Self.minimizedKey) }
    }
}

/// the shades a note can take. fixed values, so a file looks the same in light and dark.
enum NoteColor: String, CaseIterable {
    case yellow = "Yellow", green = "Green", blue = "Blue", pink = "Pink", purple = "Purple"

    /// empty or absent means the last used.
    static let defaultKey = "noteColor"
    private static let lastKey = "lastNoteColor"

    /// the shade a new note starts with.
    static var preferred: NoteColor {
        let defaults = UserDefaults.standard
        return [defaultKey, lastKey].lazy
            .compactMap { defaults.string(forKey: $0).flatMap(NoteColor.init) }
            .first ?? .yellow
    }

    func remember() {
        UserDefaults.standard.set(rawValue, forKey: Self.lastKey)
    }

    var color: NSColor {
        let (red, green, blue): (CGFloat, CGFloat, CGFloat) = switch self {
        case .yellow: (1, 0.82, 0.1)
        case .green: (0.42, 0.8, 0.36)
        case .blue: (0.36, 0.66, 0.96)
        case .pink: (0.97, 0.48, 0.66)
        case .purple: (0.68, 0.52, 0.93)
        }
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    /// whether `other` is this shade, allowing for what a pdf rounds off.
    func matches(_ other: NSColor) -> Bool {
        guard let other = other.usingColorSpace(.sRGB) else { return false }
        return abs(other.redComponent - color.redComponent) < 0.02
            && abs(other.greenComponent - color.greenComponent) < 0.02
            && abs(other.blueComponent - color.blueComponent) < 0.02
    }
}

/// a note shown as a card where its icon sits, covering the icon. drawn on screen only,
/// so the file keeps a plain note.
struct NoteBubble {
    private static let width: CGFloat = 150
    private static let padding: CGFloat = 4
    static let widest = width + 2 * padding
    private static let seam: CGFloat = 7
    /// reaches past the icon's own edge and shadow
    private static let bleed: CGFloat = 2

    private let text: NSAttributedString
    private let color: NSColor
    /// the card in its own upright space, and where that space sits on the page
    private let rect: CGRect
    private let transform: CGAffineTransform

    /// bounding box on the page, for clicks.
    var frame: CGRect { rect.applying(transform) }

    /// nil for a minimized note, which shows its icon instead, unless `peeking`.
    /// `offset` previews where a drag would put it.
    init?(_ note: PDFAnnotation, on page: PDFPage, peeking: Bool = false, offset: CGSize = .zero) {
        guard note.type == "Text", peeking || !note.isMinimized else { return nil }
        let contents = note.contents?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        text = NSAttributedString(string: contents, attributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.black,
        ])
        color = note.color

        // shortcut: long notes are cut off at 200 pt; the editor shows the rest.
        let fitted = text.boundingRect(with: CGSize(width: Self.width, height: 200),
                                       options: .usesLineFragmentOrigin)
        let icon = note.bounds.offsetBy(dx: offset.width, dy: offset.height)
        let covered = CGSize(width: icon.width + 2 * Self.bleed, height: icon.height + 2 * Self.bleed)
        let size = CGSize(
            width: max(ceil(fitted.width) + 2 * Self.padding, 60, covered.width),
            height: max(min(ceil(fitted.height), 200) + 2 * Self.padding + Self.seam, covered.height))

        // the corner of the icon that is top left on screen, however the page is turned
        let turn = ((page.rotation % 360) + 360) % 360
        let corner = switch turn {
        case 90: CGPoint(x: icon.minX, y: icon.minY)
        case 180: CGPoint(x: icon.maxX, y: icon.minY)
        case 270: CGPoint(x: icon.maxX, y: icon.maxY)
        default: CGPoint(x: icon.minX, y: icon.maxY)
        }
        let transform = CGAffineTransform(translationX: corner.x, y: corner.y)
            .rotated(by: CGFloat(turn) * .pi / 180)
        var rect = CGRect(x: -Self.bleed, y: Self.bleed - size.height, width: size.width, height: size.height)
        // no room on the right: grow to the left, still over the icon
        if !page.bounds(for: .cropBox).contains(rect.applying(transform)) {
            rect.origin.x = covered.width - Self.bleed - size.width
        }
        self.rect = rect
        self.transform = transform
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.concatenate(transform)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        let card = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        // pale enough for black text whatever the note's colour
        (color.blended(withFraction: 0.7, of: .white) ?? .white).setFill()
        card.fill()
        let deep = color.blended(withFraction: 0.15, of: .black) ?? color
        NSGraphicsContext.saveGraphicsState()
        card.addClip()
        deep.setFill()
        CGRect(x: rect.minX, y: rect.maxY - Self.seam, width: rect.width, height: Self.seam).fill()
        NSGraphicsContext.restoreGraphicsState()
        deep.setStroke()
        card.lineWidth = 0.5
        card.stroke()

        var body = rect.insetBy(dx: Self.padding, dy: Self.padding)
        body.size.height -= Self.seam
        text.draw(with: body, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}

/// the cards of one page. pdfkit lays it over its annotations, in page coordinates, and turns and zooms it.
final class NoteOverlay: NSView {
    private let page: PDFPage
    private weak var view: AnnotatingPDFView?

    init(page: PDFPage, view: AnnotatingPDFView) {
        self.page = page
        self.view = view
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// clicks go to the pdf view underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = page.bounds(for: .cropBox).origin
        context.translateBy(x: -origin.x, y: -origin.y)
        let peeked = view?.peeked
        for note in page.annotations where note !== peeked {
            NoteBubble(note, on: page)?.draw(in: context)
        }
        // on top: the note under the pointer, then the one being dragged
        if let peeked, peeked.page === page {
            NoteBubble(peeked, on: page, peeking: true)?.draw(in: context)
        }
        if let drag = view?.noteDrag, drag.page === page, let offset = drag.offset {
            NoteBubble(drag.note, on: page, peeking: true, offset: offset)?.draw(in: context)
        }
    }
}
