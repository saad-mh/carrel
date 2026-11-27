// SPDX-License-Identifier: GPL-3.0-only
//
//  SlideCanvas.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelEngines
import ImageIO

/// draws a slide's shapes in order, in slide points with the origin at the top left.
final class SlideCanvas {
    let deck: Pptx
    /// decoded no larger than a screen needs, and dropped under memory pressure.
    private let images = NSCache<NSString, CGImage>()

    init(_ deck: Pptx) {
        self.deck = deck
        images.totalCostLimit = 96 << 20
    }

    var size: CGSize { CGSize(width: deck.width, height: deck.height) }

    /// the context must be flipped.
    func draw(_ slide: Pptx.Slide, in context: CGContext, highlight: String = "") {
        let page = CGRect(origin: .zero, size: size)
        context.saveGState()
        context.clip(to: page)
        context.setFillColor(.white)
        context.fill(page)
        if let background = slide.background { fill(CGPath(rect: page, transform: nil), page, background, in: context) }
        for shape in slide.shapes { draw(shape, in: context, highlight: highlight) }
        context.restoreGState()
    }

    private func draw(_ shape: Pptx.Shape, in context: CGContext, highlight: String) {
        context.saveGState()
        defer { context.restoreGState() }
        let frame = shape.frame
        context.translateBy(x: frame.midX, y: frame.midY)
        context.rotate(by: shape.rotation * .pi / 180)
        let box = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)

        context.saveGState()
        // flips mirror the outline and picture, never the words
        context.scaleBy(x: shape.flipH ? -1 : 1, y: shape.flipV ? -1 : 1)
        let outlines = outlines(shape.geometry, in: box)
        for outline in outlines {
            if outline.filled, let fill = shape.fill { self.fill(outline.path, box, fill, in: context) }
            if outline.filled, let picture = shape.picture {
                context.saveGState()
                context.addPath(outline.path)
                context.clip()
                draw(picture, in: box, context: context)
                context.restoreGState()
            }
            if outline.stroked, let line = shape.line { stroke(outline.path, line, in: context) }
        }
        if let line = shape.line, line.startArrow || line.endArrow, case .preset(let name, _) = shape.geometry {
            arrows(name, box, line, in: context)
        }
        context.restoreGState()

        if let text = shape.text { draw(text, in: box, context: context, highlight: highlight) }
    }

    // MARK: - paint

    private func color(_ color: Pptx.Color) -> NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    private func fill(_ path: CGPath, _ box: CGRect, _ fill: Pptx.Fill, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(path)
        switch fill {
        case .solid(let solid):
            context.setFillColor(color(solid).cgColor)
            context.fillPath()
        case .gradient(let stops, let angle):
            context.clip()
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                            colors: stops.map { color($0.1).cgColor } as CFArray,
                                            locations: stops.map { CGFloat($0.0) }) else { return }
            let radians = angle * .pi / 180
            let reach = (abs(box.width * cos(radians)) + abs(box.height * sin(radians))) / 2
            let step = CGPoint(x: cos(radians) * reach, y: sin(radians) * reach)
            context.drawLinearGradient(gradient, start: CGPoint(x: box.midX - step.x, y: box.midY - step.y),
                                       end: CGPoint(x: box.midX + step.x, y: box.midY + step.y),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        case .picture(let picture):
            context.clip()
            draw(picture, in: box, context: context)
        }
    }

    private func stroke(_ path: CGPath, _ line: Pptx.Line, in context: CGContext) {
        context.saveGState()
        context.addPath(path)
        context.setStrokeColor(color(line.color).cgColor)
        context.setLineWidth(line.width)
        if line.dashed { context.setLineDash(phase: 0, lengths: [line.width * 4, line.width * 3]) }
        context.strokePath()
        context.restoreGState()
    }

    private func arrows(_ preset: String, _ box: CGRect, _ line: Pptx.Line, in context: CGContext) {
        let corners = (CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY))
        var ends: [(tip: CGPoint, from: CGPoint)] = []
        // an elbow arrives along the horizontal
        let elbow = preset.hasPrefix("bentConnector")
        if line.startArrow {
            ends.append((corners.0, elbow ? CGPoint(x: box.midX, y: box.minY) : corners.1))
        }
        if line.endArrow {
            ends.append((corners.1, elbow ? CGPoint(x: box.midX, y: box.maxY) : corners.0))
        }
        let length = max(line.width * 3.5, 6)
        context.setFillColor(color(line.color).cgColor)
        for (tip, from) in ends where tip != from {
            let angle = atan2(tip.y - from.y, tip.x - from.x)
            context.move(to: tip)
            for side in [-0.45, 0.45] {
                context.addLine(to: CGPoint(x: tip.x - length * cos(angle + side), y: tip.y - length * sin(angle + side)))
            }
            context.closePath()
            context.fillPath()
        }
    }

    private func image(_ picture: Pptx.Picture) -> CGImage? {
        if let known = images.object(forKey: picture.name as NSString) { return known }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary
        guard let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        images.setObject(image, forKey: picture.name as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    private func draw(_ picture: Pptx.Picture, in box: CGRect, context: CGContext) {
        guard var image = image(picture) else { return }
        let width = Double(image.width), height = Double(image.height)
        let kept = CGRect(x: width * picture.left, y: height * picture.top,
                          width: width * max(1 - picture.left - picture.right, 0.01),
                          height: height * max(1 - picture.top - picture.bottom, 0.01))
        image = image.cropping(to: kept) ?? image
        context.saveGState()
        context.setAlpha(picture.alpha)
        context.interpolationQuality = .high
        // images draw bottom up, in a context that runs top down
        context.translateBy(x: 0, y: box.midY * 2)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: box)
        context.restoreGState()
    }

    // MARK: - outlines

    private func outlines(_ geometry: Pptx.Geometry, in box: CGRect)
        -> [(path: CGPath, filled: Bool, stroked: Bool)] {
        switch geometry {
        case .preset(let name, let adjust):
            let open = name == "line" || name.contains("Connector")
            return [(preset(name, adjust, box), !open, true)]
        case .paths(let paths):
            return paths.map { (path($0, box), $0.filled, $0.stroked) }
        }
    }

    private func path(_ source: Pptx.Path, _ box: CGRect) -> CGPath {
        let x = source.width > 0 ? box.width / source.width : 1.0 / 12700
        let y = source.height > 0 ? box.height / source.height : 1.0 / 12700
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: box.minX + p.x * x, y: box.minY + p.y * y) }
        let path = CGMutablePath()
        for command in source.commands {
            switch command {
            case .move(let to): path.move(to: point(to))
            case .line(let to): if !path.isEmpty { path.addLine(to: point(to)) }
            case .curve(let a, let b, let to):
                if !path.isEmpty { path.addCurve(to: point(to), control1: point(a), control2: point(b)) }
            case .quad(let a, let to): if !path.isEmpty { path.addQuadCurve(to: point(to), control: point(a)) }
            case .close: if !path.isEmpty { path.closeSubpath() }
            case .arc(let radiusX, let radiusY, let start, let sweep):
                let rx = radiusX * x, ry = radiusY * y
                guard !path.isEmpty, rx != 0, ry != 0 else { continue }
                let from = path.currentPoint
                let transform = CGAffineTransform(translationX: from.x - rx * cos(start), y: from.y - ry * sin(start))
                    .scaledBy(x: rx, y: ry)
                path.addRelativeArc(center: .zero, radius: 1, startAngle: start, delta: sweep, transform: transform)
            }
        }
        return path
    }

    /// the common built-in shapes. the rest are drawn as boxes.
    private func preset(_ name: String, _ adjust: Double?, _ box: CGRect) -> CGPath {
        let w = box.width, h = box.height
        func polygon(_ points: [(Double, Double)]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: box.minX + $0.0 * w, y: box.minY + $0.1 * h) })
            path.closeSubpath()
            return path
        }
        // how far a slanted side reaches in, as a fraction of the width
        let slant = min((adjust ?? 0.25) * min(w, h) / max(w, 1), 0.5)
        let head = min(0.5 * min(w, h) / max(w, 1), 1), tall = min(0.5 * min(w, h) / max(h, 1), 1)
        switch name {
        case "ellipse", "flowChartConnector": return CGPath(ellipseIn: box, transform: nil)
        case "roundRect", "flowChartAlternateProcess":
            let radius = min(max(adjust ?? 0.16667, 0), 0.5) * min(w, h)
            return CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case "flowChartTerminator":
            return CGPath(roundedRect: box, cornerWidth: min(w, h) / 2, cornerHeight: min(w, h) / 2, transform: nil)
        case "line", "straightConnector1", "curvedConnector3", "bentConnector2", "bentConnector3":
            let path = CGMutablePath()
            path.move(to: CGPoint(x: box.minX, y: box.minY))
            if name == "bentConnector3" {
                path.addLine(to: CGPoint(x: box.midX, y: box.minY))
                path.addLine(to: CGPoint(x: box.midX, y: box.maxY))
            } else if name == "bentConnector2" {
                path.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            }
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            return path
        case "triangle": return polygon([(adjust ?? 0.5, 0), (1, 1), (0, 1)])
        case "rtTriangle": return polygon([(0, 0), (1, 1), (0, 1)])
        case "diamond", "flowChartDecision": return polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
        case "parallelogram", "flowChartInputOutput": return polygon([(slant, 0), (1, 0), (1 - slant, 1), (0, 1)])
        case "trapezoid": return polygon([(slant, 0), (1 - slant, 0), (1, 1), (0, 1)])
        case "hexagon": return polygon([(slant, 0), (1 - slant, 0), (1, 0.5), (1 - slant, 1), (slant, 1), (0, 0.5)])
        case "chevron":
            return polygon([(0, 0), (1 - head, 0), (1, 0.5), (1 - head, 1), (0, 1), (head, 0.5)])
        case "homePlate": return polygon([(0, 0), (1 - head, 0), (1, 0.5), (1 - head, 1), (0, 1)])
        case "rightArrow":
            return polygon([(0, 0.25), (1 - head, 0.25), (1 - head, 0), (1, 0.5), (1 - head, 1), (1 - head, 0.75),
                            (0, 0.75)])
        case "leftArrow":
            return polygon([(1, 0.25), (head, 0.25), (head, 0), (0, 0.5), (head, 1), (head, 0.75), (1, 0.75)])
        case "downArrow":
            return polygon([(0.25, 0), (0.25, 1 - tall), (0, 1 - tall), (0.5, 1), (1, 1 - tall), (0.75, 1 - tall),
                            (0.75, 0)])
        case "upArrow":
            return polygon([(0.25, 1), (0.25, tall), (0, tall), (0.5, 0), (1, tall), (0.75, tall), (0.75, 1)])
        default: return CGPath(rect: box, transform: nil)
        }
    }

    // MARK: - text

    private func font(_ run: Pptx.Run, scale: Double) -> NSFont {
        let size = max(run.size * scale * (run.baseline == 0 ? 1 : 0.65), 1)
        var traits: NSFontTraitMask = []
        if run.bold { traits.insert(.boldFontMask) }
        if run.italic { traits.insert(.italicFontMask) }
        func face(_ family: String, _ size: Double) -> NSFont? {
            NSFontManager.shared.font(withFamily: family, traits: traits, weight: run.bold ? 9 : 5, size: size)
        }
        if let family = run.font, let font = face(family, size) { return font }
        // office's fonts are often not installed. they run narrower than the stand-in, so it is set smaller
        let narrower: Double = run.font?.hasPrefix("Calibri") == true ? 0.9 : run.font?.hasPrefix("Aptos") == true ? 0.95 : 1
        if let font = face("Helvetica Neue", size * narrower) { return font }
        return .systemFont(ofSize: size)
    }

    private func attributes(_ run: Pptx.Run, scale: Double, style: NSParagraphStyle)
        -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(run, scale: scale), .foregroundColor: color(run.color), .paragraphStyle: style,
        ]
        if run.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if run.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if run.baseline != 0 { attributes[.baselineOffset] = run.baseline * run.size * scale }
        return attributes
    }

    private func string(_ body: Pptx.TextBody, scale: Double) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        for (index, paragraph) in body.paragraphs.enumerated() {
            let style = NSMutableParagraphStyle()
            style.alignment = switch paragraph.alignment {
            case .left: paragraph.rightToLeft ? .right : .left
            case .center: .center
            case .right: .right
            case .justified: .justified
            }
            style.baseWritingDirection = paragraph.rightToLeft ? .rightToLeft : .leftToRight
            style.headIndent = max(paragraph.marginLeft, 0)
            style.firstLineHeadIndent = max(paragraph.marginLeft + paragraph.indent, 0)
            style.tabStops = [NSTextTab(textAlignment: .left, location: style.headIndent)]
            if let points = paragraph.linePoints {
                style.minimumLineHeight = points * scale
                style.maximumLineHeight = points * scale
            } else {
                style.lineHeightMultiple = paragraph.lineMultiple
            }
            // the first line of a box starts at its top
            style.paragraphSpacingBefore = index == 0 ? 0 : paragraph.spaceBefore * scale
            style.paragraphSpacing = paragraph.spaceAfter * scale

            if let bullet = paragraph.bullet {
                result.append(NSAttributedString(string: bullet.text + "\t",
                                                 attributes: attributes(bullet, scale: scale, style: style)))
            }
            for run in paragraph.runs {
                result.append(NSAttributedString(string: run.text,
                                                 attributes: attributes(run, scale: scale, style: style)))
            }
            // the break carries the size, so empty lines keep their height
            var end = paragraph.runs.last ?? Pptx.Run()
            if paragraph.runs.isEmpty { end.size = paragraph.size }
            let mark = index == body.paragraphs.count - 1 ? (paragraph.runs.isEmpty ? " " : "") : "\n"
            result.append(NSAttributedString(string: mark, attributes: attributes(end, scale: scale, style: style)))
        }
        return result
    }

    private func draw(_ body: Pptx.TextBody, in box: CGRect, context: CGContext, highlight: String) {
        context.saveGState()
        defer { context.restoreGState() }
        var box = box
        if body.rotation != 0 {
            context.rotate(by: body.rotation * .pi / 180)
            box = CGRect(x: -box.height / 2, y: -box.width / 2, width: box.height, height: box.width)
        }
        let inner = CGRect(x: box.minX + body.left, y: box.minY + body.top,
                           width: max(box.width - body.left - body.right, 1),
                           height: max(box.height - body.top - body.bottom, 1))
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let width = body.wraps ? inner.width : 100_000

        var scale = body.scale
        var text = string(body, scale: scale)
        var used = text.boundingRect(with: CGSize(width: width, height: 100_000), options: options)
        // substitute fonts run wider, so text that was made to fit is fitted again
        while body.shrinks, used.height > inner.height, scale > 0.4 {
            scale *= 0.92
            text = string(body, scale: scale)
            used = text.boundingRect(with: CGSize(width: width, height: 100_000), options: options)
        }

        if !highlight.isEmpty {
            let plain = text.string as NSString
            var rest = NSRange(location: 0, length: plain.length)
            while rest.length > 0 {
                let found = plain.range(of: highlight, options: [.caseInsensitive, .diacriticInsensitive], range: rest)
                if found.location == NSNotFound { break }
                text.addAttributes([.backgroundColor: NSColor.systemYellow, .foregroundColor: NSColor.black],
                                   range: found)
                rest = NSRange(location: NSMaxRange(found), length: plain.length - NSMaxRange(found))
            }
        }

        let y = switch body.anchor {
        case .top: inner.minY
        case .middle: inner.midY - used.height / 2
        case .bottom: inner.maxY - used.height
        }
        var x = inner.minX
        var span = width
        if !body.wraps {
            // an unwrapped line keeps its alignment about the box
            span = ceil(used.width) + 1
            switch body.paragraphs.first?.alignment {
            case .center: x = inner.midX - span / 2
            case .right: x = inner.maxX - span
            default: break
            }
        }
        text.draw(with: CGRect(x: x, y: y, width: span, height: ceil(used.height) + 1), options: options)
    }
}
