// SPDX-License-Identifier: GPL-3.0-only
//
//  NoteBubble.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import PDFKit

nonisolated extension PDFAnnotation {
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

/// a note's text beside its icon. drawn on screen only, so the file keeps a plain note.
/// pdfkit may draw pages off the main thread, hence `nonisolated`.
nonisolated struct NoteBubble {
    private static let width: CGFloat = 150
    private static let padding: CGFloat = 4

    private let text: NSAttributedString
    private let color: NSColor
    /// the bubble in its own upright space, and where that space sits on the page
    private let rect: CGRect
    private let transform: CGAffineTransform

    /// bounding box on the page, for clicks.
    var frame: CGRect { rect.applying(transform) }

    init?(_ note: PDFAnnotation, on page: PDFPage) {
        guard note.type == "Text", !note.isMinimized,
              let contents = note.contents?.trimmingCharacters(in: .whitespacesAndNewlines), !contents.isEmpty
        else { return nil }
        text = NSAttributedString(string: contents, attributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.black,
        ])
        color = note.color

        // shortcut: long notes are cut off at 200 pt; the editor shows the rest.
        let fitted = text.boundingRect(with: CGSize(width: Self.width, height: 200),
                                       options: .usesLineFragmentOrigin)
        let size = CGSize(width: ceil(fitted.width) + 2 * Self.padding,
                          height: min(ceil(fitted.height), 200) + 2 * Self.padding)

        // the corner of the icon that is top right on screen, however the page is turned
        let icon = note.bounds
        let turn = ((page.rotation % 360) + 360) % 360
        let corner = switch turn {
        case 90: CGPoint(x: icon.minX, y: icon.maxY)
        case 180: CGPoint(x: icon.minX, y: icon.minY)
        case 270: CGPoint(x: icon.maxX, y: icon.minY)
        default: CGPoint(x: icon.maxX, y: icon.maxY)
        }
        let transform = CGAffineTransform(translationX: corner.x, y: corner.y)
            .rotated(by: CGFloat(turn) * .pi / 180)
        var rect = CGRect(x: 2, y: -size.height, width: size.width, height: size.height)
        // no room on the right: go to the left of the icon
        if !page.bounds(for: .cropBox).contains(rect.applying(transform)) {
            rect.origin.x = -icon.width - 2 - size.width
        }
        self.rect = rect
        self.transform = transform
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.concatenate(transform)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let box = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        // pale enough for black text whatever the note's colour
        (color.blended(withFraction: 0.7, of: .white) ?? .white).setFill()
        box.fill()
        color.setStroke()
        box.lineWidth = 0.5
        box.stroke()
        text.draw(with: rect.insetBy(dx: Self.padding, dy: Self.padding),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}
