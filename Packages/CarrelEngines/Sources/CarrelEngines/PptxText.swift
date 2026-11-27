// SPDX-License-Identifier: GPL-3.0-only
//
//  PptxText.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

extension PptxParser {
    /// the text of a shape. styles run from the weakest to the strongest list style,
    /// and bodies the same for the box's own settings.
    func text(_ body: XMLNode, bodies: [XMLNode], styles: [XMLNode], theme: PptxTheme,
              fontColor: Pptx.Color?, number: Int) -> Pptx.TextBody? {
        var result = Pptx.TextBody()
        for properties in bodies {
            func inset(_ key: String) -> Double? { Self.points(properties[key]) }
            result.left = inset("lIns") ?? result.left
            result.top = inset("tIns") ?? result.top
            result.right = inset("rIns") ?? result.right
            result.bottom = inset("bIns") ?? result.bottom
            switch properties["anchor"] {
            case "t": result.anchor = .top
            case "ctr": result.anchor = .middle
            case "b": result.anchor = .bottom
            default: break
            }
            if let wrap = properties["wrap"] { result.wraps = wrap != "none" }
            switch properties["vert"] {
            case "vert", "eaVert": result.rotation = 90
            case "vert270": result.rotation = 270
            case "horz": result.rotation = 0
            default: break
            }
            if let fit = properties.child("normAutofit") {
                result.shrinks = true
                result.scale = Self.fraction(fit["fontScale"]) ?? 1
            } else if properties.child("noAutofit") != nil || properties.child("spAutoFit") != nil {
                result.shrinks = false
                result.scale = 1
            }
        }

        let lists = styles + [body.child("lstStyle")].compactMap { $0 }
        /// how far each level's numbering has counted.
        var counts: [Int: Int] = [:]
        for node in body.all("p") {
            let own = node.child("pPr")
            let level = min(max(Int(own?["lvl"] ?? "") ?? 0, 0), 8)
            let chain = lists.compactMap { $0.child("defPPr") }
                + lists.compactMap { $0.child("lvl\(level + 1)pPr") } + [own].compactMap { $0 }
            let defaults = chain.compactMap { $0.child("defRPr") }
            var paragraph = Pptx.Paragraph()

            var bullet: XMLNode?
            var bulletColor: Pptx.Color?
            var bulletFont: String?
            var bulletScale = 1.0
            for properties in chain {
                switch properties["algn"] {
                case "l": paragraph.alignment = .left
                case "ctr": paragraph.alignment = .center
                case "r": paragraph.alignment = .right
                case "just", "dist": paragraph.alignment = .justified
                default: break
                }
                paragraph.marginLeft = Self.points(properties["marL"]) ?? paragraph.marginLeft
                paragraph.indent = Self.points(properties["indent"]) ?? paragraph.indent
                if let value = properties["rtl"] { paragraph.rightToLeft = value == "1" }
                if let spacing = properties.child("lnSpc") {
                    if let points = Self.number(spacing.child("spcPts")?["val"]) { paragraph.linePoints = points / 100 }
                    if let multiple = Self.fraction(spacing.child("spcPct")?["val"]) {
                        paragraph.lineMultiple = multiple
                        paragraph.linePoints = nil
                    }
                }
                for child in properties.children {
                    switch child.name {
                    case "buNone", "buChar", "buAutoNum", "buBlip": bullet = child
                    case "buClr": bulletColor = theme.color(in: child)
                    case "buFont": bulletFont = child["typeface"]
                    case "buSzPct": bulletScale = Self.fraction(child["val"]) ?? 1
                    default: break
                    }
                }
            }

            func run(_ properties: XMLNode?) -> Pptx.Run {
                var run = Pptx.Run()
                run.font = theme.minorFont
                run.color = fontColor ?? theme.colors[theme.map["tx1"] ?? "dk1"] ?? run.color
                for properties in defaults + [properties].compactMap({ $0 }) {
                    if let size = Self.number(properties["sz"]) { run.size = min(max(size / 100, 1), 1000) }
                    if let value = properties["b"] { run.bold = value == "1" || value == "true" }
                    if let value = properties["i"] { run.italic = value == "1" || value == "true" }
                    if let value = properties["u"] { run.underline = value != "none" }
                    if let value = properties["strike"] { run.strikethrough = value != "noStrike" }
                    if let value = Self.fraction(properties["baseline"]) { run.baseline = value }
                    if let color = theme.color(in: properties.child("solidFill")) { run.color = color }
                    if let first = theme.color(in: properties.find("gs")) { run.color = first }
                    if let font = theme.font(properties.child("latin")?["typeface"]) { run.font = font }
                    if properties.child("hlinkClick") != nil {
                        run.underline = true
                        run.color = theme.colors["hlink"] ?? run.color
                    }
                }
                return run
            }

            for child in node.children {
                switch child.name {
                case "r", "fld":
                    var piece = run(child.child("rPr"))
                    piece.text = child["type"] == "slidenum" ? "\(number)" : child.child("t")?.text ?? ""
                    paragraph.runs.append(piece)
                case "br":
                    var piece = run(child.child("rPr"))
                    piece.text = "\u{2028}"
                    paragraph.runs.append(piece)
                case "AlternateContent", "m":
                    var piece = run(nil)
                    piece.text = "[equation not shown]"
                    paragraph.runs.append(piece)
                default: break
                }
            }

            let first = paragraph.runs.first ?? run(node.child("endParaRPr"))
            paragraph.size = first.size
            func space(_ name: String) -> Double {
                guard let spacing = chain.compactMap({ $0.child(name) }).last else { return 0 }
                if let points = Self.number(spacing.child("spcPts")?["val"]) { return points / 100 }
                return (Self.fraction(spacing.child("spcPct")?["val"]) ?? 0) * paragraph.size
            }
            paragraph.spaceBefore = space("spcBef")
            paragraph.spaceAfter = space("spcAft")

            // an empty line shows no bullet and does not count
            if let bullet, bullet.name != "buNone", paragraph.runs.contains(where: { !$0.text.isEmpty }) {
                var mark = first
                mark.underline = false
                mark.strikethrough = false
                mark.baseline = 0
                mark.size *= bulletScale
                mark.color = bulletColor ?? mark.color
                if bullet.name == "buAutoNum" {
                    for deeper in counts.keys where deeper > level { counts[deeper] = nil }
                    let start = Int(bullet["startAt"] ?? "") ?? 1
                    let count = counts[level].map { $0 + 1 } ?? min(max(start, 1), 32767)
                    counts[level] = count
                    mark.text = Self.autoNumber(count, bullet["type"] ?? "arabicPeriod")
                } else {
                    // glyphs from symbol fonts mean nothing without the font
                    let glyph = bullet["char"] ?? "•"
                    let symbol = ["Wingdings", "Symbol", "Webdings"].contains { bulletFont?.hasPrefix($0) == true }
                        || glyph.unicodeScalars.contains { (0xE000...0xF8FF).contains($0.value) }
                    mark.text = symbol ? "•" : glyph
                    if !symbol, let font = theme.font(bulletFont) { mark.font = font }
                }
                paragraph.bullet = mark
            } else if !paragraph.runs.isEmpty {
                counts[level] = nil
            }
            result.paragraphs.append(paragraph)
        }
        return result.paragraphs.contains { !$0.runs.isEmpty } ? result : nil
    }

    private static func autoNumber(_ count: Int, _ type: String) -> String {
        let format = type.hasPrefix("alphaLc") ? "lowerLetter" : type.hasPrefix("alphaUc") ? "upperLetter"
            : type.hasPrefix("romanLc") ? "lowerRoman" : type.hasPrefix("romanUc") ? "upperRoman" : "decimal"
        let number = Numbering.format(count, as: format)
        if type.hasSuffix("ParenBoth") { return "(\(number))" }
        if type.hasSuffix("ParenR") { return "\(number))" }
        return type.hasSuffix("Plain") ? number : "\(number)."
    }
}
