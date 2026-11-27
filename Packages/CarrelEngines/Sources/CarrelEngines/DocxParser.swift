// SPDX-License-Identifier: GPL-3.0-only
//
//  DocxParser.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

struct DocxParser {
    private struct Relation {
        let type: String, target: String, external: Bool
    }

    private let package: OfficePackage
    /// relations of the part being read, which notes have their own set of.
    private var relations: [String: Relation] = [:]
    private var styles: [String: XMLNode] = [:]
    private var numbering = Numbering()
    private var notePools: [String: (notes: [String: XMLNode], relations: [String: Relation])] = [:]
    private var result = Docx()
    private var inNote = false
    /// images repeat cheaply in a document but not in the page built from it.
    private var imageBudget = 60 << 20

    init(_ package: OfficePackage) throws {
        self.package = package
    }

    mutating func document() throws -> Docx {
        let root = try relationships(of: "")
        let main = root.values.first { $0.type == "officeDocument" }?.target ?? "word/document.xml"
        guard let body = try tree(main)?.child("body") else { throw OfficeError.notOffice }

        relations = try relationships(of: main)
        for relation in relations.values where !relation.external {
            switch relation.type {
            case "styles":
                for style in try tree(relation.target)?.all("style") ?? [] {
                    if let id = style["styleId"] { styles[id] = style }
                }
            case "numbering":
                if let node = try tree(relation.target) { numbering = Numbering(node) }
            case "footnotes", "endnotes":
                let kind = String(relation.type.dropLast())
                var notes: [String: XMLNode] = [:]
                for note in try tree(relation.target)?.all(kind) ?? [] {
                    if let id = note["id"] { notes[id] = note }
                }
                notePools[kind] = (notes, try relationships(of: relation.target))
            default:
                break
            }
        }
        result.blocks = try blocks(body)
        return result
    }

    // MARK: - parts

    private func tree(_ name: String) throws -> XMLNode? {
        try package.part(name).map(XMLNode.parse)
    }

    private func relationships(of part: String) throws -> [String: Relation] {
        var folder = part.split(separator: "/").map(String.init)
        let file = folder.popLast() ?? ""
        let path = (folder + ["_rels", file + ".rels"]).joined(separator: "/")
        var found: [String: Relation] = [:]
        for node in try tree(path)?.children ?? [] {
            guard let id = node["Id"], let target = node["Target"] else { continue }
            let external = node["TargetMode"] == "External"
            // targets are relative to the part, and only ever name an entry in the zip
            var names = target.hasPrefix("/") ? [] : folder
            if !external {
                for name in target.split(separator: "/") {
                    if name == ".." { _ = names.popLast() } else if name != "." { names.append(String(name)) }
                }
            }
            found[id] = Relation(type: String(node["Type"]?.split(separator: "/").last ?? ""),
                                 target: external ? target : names.joined(separator: "/"), external: external)
        }
        return found
    }

    // MARK: - blocks

    private mutating func blocks(_ node: XMLNode) throws -> [Docx.Block] {
        var found: [Docx.Block] = []
        for child in node.children {
            try Task.checkCancellation()
            switch child.name {
            case "p": found.append(.paragraph(try paragraph(child)))
            case "tbl": found.append(.table(try rows(child)))
            case "sdt": if let content = child.child("sdtContent") { found += try blocks(content) }
            case "customXml", "ins", "moveTo": found += try blocks(child)
            case "AlternateContent": if let choice = child.child("Choice") { found += try blocks(choice) }
            case "altChunk": found.append(.paragraph(.init(content: [missing("Embedded content")])))
            case "oMathPara": found.append(.paragraph(.init(content: [missing("Equation")])))
            default: break
            }
        }
        return found
    }

    private mutating func paragraph(_ node: XMLNode) throws -> Docx.Paragraph {
        let properties = node.child("pPr")
        let chain = styleChain(properties?.child("pStyle")?["val"])
        var paragraph = Docx.Paragraph()
        paragraph.heading = heading(properties, chain)

        switch properties?.child("jc")?["val"] {
        case "center": paragraph.alignment = "center"
        case "right", "end": paragraph.alignment = "right"
        case "both", "distribute": paragraph.alignment = "justify"
        default: break
        }
        paragraph.rightToLeft = isOn(properties?.child("bidi")) ?? false

        // a heading's look comes from carrel, so only body styles pass theirs to the text
        var base = Docx.Format()
        if paragraph.heading == nil {
            for style in chain.reversed() { apply(style.child("rPr"), to: &base) }
        }
        paragraph.content = try inlines(node, base)

        let numbers = ([properties] + chain.map { $0.child("pPr") }).compactMap { $0?.child("numPr") }
        if let id = numbers.lazy.compactMap({ $0.child("numId")?["val"] }).first {
            let level = numbers.lazy.compactMap { $0.child("ilvl")?["val"] }.first.flatMap { Int($0) } ?? 0
            paragraph.list = numbering.next(id, level: level)
        }
        return paragraph
    }

    private func styleChain(_ id: String?) -> [XMLNode] {
        var chain: [XMLNode] = []
        var next = id
        // bounded, as a style may claim to be based on itself
        while let id = next, let style = styles[id], chain.count < 12 {
            chain.append(style)
            next = style.child("basedOn")?["val"]
        }
        return chain
    }

    private func heading(_ properties: XMLNode?, _ chain: [XMLNode]) -> Int? {
        for style in chain {
            let name = style.child("name")?["val"]?.lowercased() ?? ""
            if name == "title" { return 0 }
            if name.hasPrefix("heading "), let level = Int(name.dropFirst(8)), (1...9).contains(level) { return level }
        }
        let outlines = ([properties] + chain.map { $0.child("pPr") }).compactMap { $0?.child("outlineLvl")?["val"] }
        guard let level = outlines.first.flatMap({ Int($0) }), (0..<9).contains(level) else { return nil }
        return level + 1
    }

    private mutating func rows(_ table: XMLNode) throws -> [Docx.Row] {
        var rows: [Docx.Row] = []
        /// the cell each grid column is merged down from.
        var origins: [Int: (row: Int, cell: Int)] = [:]
        for node in unwrapped(table, "tr") {
            var row = Docx.Row()
            let properties = node.child("trPr")
            row.header = isOn(properties?.child("tblHeader")) ?? false
            var column = properties?.child("gridBefore")?["val"].flatMap { Int($0) } ?? 0
            for cell in unwrapped(node, "tc") {
                let properties = cell.child("tcPr")
                let span = min(max(properties?.child("gridSpan")?["val"].flatMap { Int($0) } ?? 1, 1), 100)
                let merge = properties?.child("vMerge")
                defer { column += span }
                if let merge, merge["val"] != "restart", let origin = origins[column] {
                    rows[origin.row].cells[origin.cell].rows += 1
                    continue
                }
                origins[column] = merge == nil ? nil : (rows.count, row.cells.count)
                row.cells.append(Docx.Cell(blocks: try blocks(cell), columns: span,
                                           fill: hex(properties?.child("shd")?["fill"])))
            }
            rows.append(row)
        }
        return rows
    }

    /// rows and cells can be wrapped in content controls or tracked insertions.
    private func unwrapped(_ node: XMLNode, _ name: String) -> [XMLNode] {
        node.children.flatMap { child -> [XMLNode] in
            switch child.name {
            case name: [child]
            case "sdt": child.child("sdtContent").map { unwrapped($0, name) } ?? []
            case "customXml", "ins", "moveTo": unwrapped(child, name)
            default: []
            }
        }
    }

    // MARK: - inline

    private mutating func inlines(_ node: XMLNode, _ base: Docx.Format) throws -> [Docx.Inline] {
        var found: [Docx.Inline] = []
        for child in node.children {
            switch child.name {
            case "r": found += try run(child, base)
            case "hyperlink":
                let content = try inlines(child, base)
                if let id = child["id"], let relation = relations[id], relation.external {
                    found.append(.link(relation.target, content))
                } else if let anchor = child["anchor"] {
                    found.append(.link("#" + anchor, content))
                } else {
                    found += content
                }
            // deletions are left out, so tracked changes read as the final text
            case "ins", "moveTo", "smartTag", "customXml", "fldSimple", "dir", "bdo", "sdtContent":
                found += try inlines(child, base)
            case "sdt": if let content = child.child("sdtContent") { found += try inlines(content, base) }
            case "AlternateContent": if let choice = child.child("Choice") { found += try inlines(choice, base) }
            case "bookmarkStart": if let name = child["name"] { found.append(.anchor(name)) }
            case "oMath", "oMathPara": found.append(missing("Equation"))
            default: break
            }
        }
        return found
    }

    private mutating func run(_ node: XMLNode, _ base: Docx.Format) throws -> [Docx.Inline] {
        let properties = node.child("rPr")
        if isOn(properties?.child("vanish")) == true { return [] }
        var format = base
        for style in styleChain(properties?.child("rStyle")?["val"]).reversed() {
            apply(style.child("rPr"), to: &format)
        }
        apply(properties, to: &format)
        return try content(node, format)
    }

    private mutating func content(_ node: XMLNode, _ format: Docx.Format) throws -> [Docx.Inline] {
        var found: [Docx.Inline] = []
        for child in node.children {
            switch child.name {
            case "t": found.append(.text(child.text, format))
            case "tab", "ptab": found.append(.text("\t", format))
            case "br", "cr": found.append(.lineBreak)
            case "noBreakHyphen": found.append(.text("\u{2011}", format))
            case "sym":
                // symbol fonts use private codes that mean nothing without the font
                let code = child["char"].flatMap { UInt32($0, radix: 16) }
                let scalar = code.flatMap(Unicode.Scalar.init).flatMap { (0xE000...0xF8FF).contains($0.value) ? nil : $0 }
                found.append(.text(scalar.map { String($0) } ?? "•", format))
            case "drawing": found.append(try drawing(child))
            case "pict": found.append(try picture(child))
            case "object": found.append(missing("Embedded object"))
            case "footnoteReference": try note("footnote", child["id"]).map { found.append($0) }
            case "endnoteReference": try note("endnote", child["id"]).map { found.append($0) }
            case "AlternateContent": if let choice = child.child("Choice") { found += try content(choice, format) }
            default: break
            }
        }
        return found
    }

    private mutating func note(_ kind: String, _ id: String?) throws -> Docx.Inline? {
        guard !inNote, let id, let pool = notePools[kind], let node = pool.notes[id] else { return nil }
        let outer = relations
        relations = pool.relations
        inNote = true
        defer {
            relations = outer
            inNote = false
        }
        result.notes.append(try blocks(node))
        return .note(result.notes.count)
    }

    private mutating func missing(_ name: String) -> Docx.Inline {
        result.missing[name, default: 0] += 1
        return .missing(name)
    }

    private mutating func drawing(_ node: XMLNode) throws -> Docx.Inline {
        let kind = node.find("graphicData")?["uri"]?.split(separator: "/").last
        if kind == "chart" || kind == "chartex" { return missing("Chart") }
        if kind == "diagram" { return missing("SmartArt") }
        if node.find("txbx") != nil { return missing("Text box") }
        guard let blip = node.find("blip") else { return missing("Drawing") }
        // 9525 english metric units to a pixel
        let extent = node.find("extent")
        func pixels(_ key: String) -> Int? { extent?[key].flatMap { Int($0) }.map { $0 / 9525 } }
        return try image(blip["embed"], width: pixels("cx"), height: pixels("cy"),
                         alt: node.find("docPr")?["descr"] ?? "")
    }

    /// the older markup some tools still write.
    private mutating func picture(_ node: XMLNode) throws -> Docx.Inline {
        if node.find("textbox") != nil { return missing("Text box") }
        guard let data = node.find("imagedata") else { return missing("Drawing") }
        return try image(data["id"], width: nil, height: nil, alt: data["title"] ?? "")
    }

    private mutating func image(_ id: String?, width: Int?, height: Int?, alt: String) throws -> Docx.Inline {
        guard let id, let relation = relations[id], !relation.external,
              let data = try package.part(relation.target), data.count <= imageBudget else { return missing("Image") }
        let type: String
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { type = "image/png" }
        else if data.starts(with: [0xFF, 0xD8, 0xFF]) { type = "image/jpeg" }
        else if data.starts(with: Array("GIF8".utf8)) { type = "image/gif" }
        else { return missing("Image") }
        imageBudget -= data.count
        return .image(data, type: type, width: width, height: height, alt: alt)
    }

    // MARK: - formatting

    private func isOn(_ node: XMLNode?) -> Bool? {
        node.map { !["0", "false", "off", "none"].contains($0["val"]) }
    }

    private func hex(_ value: String?) -> String? {
        guard let value, value.count == 6, value.allSatisfy(\.isHexDigit) else { return nil }
        return value.uppercased()
    }

    private func apply(_ properties: XMLNode?, to format: inout Docx.Format) {
        for node in properties?.children ?? [] {
            let on = isOn(node) ?? true
            switch node.name {
            case "b": format.bold = on
            case "i": format.italic = on
            case "u": format.underline = on
            case "strike", "dstrike": format.strikethrough = on
            case "caps": format.capitals = on
            case "vertAlign":
                format.superscript = node["val"] == "superscript"
                format.subscript = node["val"] == "subscript"
            case "color":
                // plain black and white are the page's own colours, which flip in dark mode
                format.color = hex(node["val"]).flatMap { ["000000", "FFFFFF"].contains($0) ? nil : $0 }
            case "highlight": format.highlight = Self.highlights[node["val"] ?? ""]
            case "shd": if let fill = hex(node["fill"]), fill != "FFFFFF" { format.highlight = fill }
            default: break
            }
        }
    }

    private static let highlights = [
        "yellow": "FFFF00", "green": "00FF00", "cyan": "00FFFF", "magenta": "FF00FF", "blue": "0000FF",
        "red": "FF0000", "darkBlue": "000080", "darkCyan": "008080", "darkGreen": "008000",
        "darkMagenta": "800080", "darkRed": "800000", "darkYellow": "808000", "darkGray": "808080",
        "lightGray": "C0C0C0", "black": "000000",
    ]
}
