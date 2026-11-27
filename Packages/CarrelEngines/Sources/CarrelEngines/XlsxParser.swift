// SPDX-License-Identifier: GPL-3.0-only
//
//  XlsxParser.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

struct XlsxParser {
    /// shortcut: a cap on memory, not on the format. about as much as an 8 gb mac scrolls happily.
    static let cellLimit = 2_000_000

    private let package: OfficePackage
    private var result = Workbook()

    init(_ package: OfficePackage) {
        self.package = package
    }

    mutating func workbook() throws -> Workbook {
        let root = try package.relationships(of: "")
        let main = root.values.first { $0.type == "officeDocument" }?.target ?? "xl/workbook.xml"
        guard let book = try tree(main), book.name == "workbook",
              let sheets = book.child("sheets") else { throw OfficeError.notOffice }
        result.date1904 = ["1", "true"].contains(book.child("workbookPr")?["date1904"])

        let relations = try package.relationships(of: main)
        var theme: [String] = []
        var shared: [String] = []
        if let part = relations.values.first(where: { $0.type == "theme" }) {
            theme = Self.colors(try tree(part.target))
        }
        if let part = relations.values.first(where: { $0.type == "styles" }),
           let styles = try tree(part.target) {
            result.styles = Self.styles(styles, theme: theme)
        }
        if let part = relations.values.first(where: { $0.type == "sharedStrings" }),
           let data = try package.part(part.target) {
            let reader = StringsReader()
            try reader.read(data)
            shared = reader.strings
        }

        var cells = 0
        for sheet in sheets.all("sheet") where sheet["state"] ?? "visible" == "visible" {
            try Task.checkCancellation()
            // "id" is the relationship; "sheetId" is something else
            guard let id = sheet["id"], let relation = relations[id] else { continue }
            guard relation.type == "worksheet", let data = try package.part(relation.target) else {
                result.missing["Chart sheet", default: 0] += 1
                continue
            }
            let reader = SheetReader(name: sheet["name"] ?? "Sheet", shared: shared, room: Self.cellLimit - cells)
            try reader.read(data)
            cells += reader.count
            if reader.truncated { result.truncated = true }
            for (kind, count) in reader.missing { result.missing[kind, default: 0] += count }
            result.sheets.append(reader.sheet)
        }
        guard !result.sheets.isEmpty else { throw OfficeError.notOffice }
        return result
    }

    private func tree(_ name: String) throws -> XMLNode? {
        try package.part(name).map(XMLNode.parse)
    }

    // MARK: - styles

    /// theme colours in the order cells number them.
    private static func colors(_ theme: XMLNode?) -> [String] {
        guard let scheme = theme?.find("clrScheme") else { return [] }
        var found = scheme.children.map { $0.child("srgbClr")?["val"] ?? $0.child("sysClr")?["lastClr"] ?? "000000" }
        // cells count light before dark, the theme the other way round
        if found.count >= 4 {
            found.swapAt(0, 1)
            found.swapAt(2, 3)
        }
        return found
    }

    /// shortcut: the old indexed palette is ignored; only rgb and theme colours show.
    private static func color(_ node: XMLNode?, theme: [String]) -> String? {
        guard let node else { return nil }
        var hex: String?
        if let rgb = node["rgb"] {
            hex = String(rgb.suffix(6))
        } else if let index = node["theme"].flatMap({ Int($0) }), theme.indices.contains(index) {
            hex = theme[index]
        }
        guard let hex, hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        // tint lightens towards white, or darkens towards black when negative
        let tint = max(-1, min(1, node["tint"].flatMap { Double($0) } ?? 0))
        // spelled out in steps: older compilers give up on it as one expression
        let mixed = [value >> 16, value >> 8 & 0xFF, value & 0xFF].map { (channel: Int) -> Int in
            let level = Double(channel)
            let tinted: Double = tint > 0 ? level + (255 - level) * tint : level * (1 + tint)
            return Int(tinted.rounded())
        }
        return String(format: "%02X%02X%02X", mixed[0], mixed[1], mixed[2])
    }

    private static func styles(_ root: XMLNode, theme: [String]) -> [Workbook.Style] {
        var formats = NumberFormat.builtIn
        for node in root.child("numFmts")?.all("numFmt") ?? [] {
            if let id = node["numFmtId"].flatMap({ Int($0) }), let code = node["formatCode"] { formats[id] = code }
        }
        let on = { (node: XMLNode?) in node.map { !["0", "false"].contains($0["val"]) } ?? false }
        let fonts = (root.child("fonts")?.all("font") ?? []).enumerated().map { index, font in
            var style = Workbook.Style()
            style.bold = on(font.child("b"))
            style.italic = on(font.child("i"))
            // the first font is the ordinary one, whose black should follow the system
            let color = color(font.child("color"), theme: theme)
            if index > 0, color != "000000" { style.color = color }
            return style
        }
        let fills = (root.child("fills")?.all("fill") ?? []).map { fill -> String? in
            guard let pattern = fill.child("patternFill"), pattern["patternType"] == "solid" else { return nil }
            return color(pattern.child("fgColor"), theme: theme)
        }
        let found = (root.child("cellXfs")?.all("xf") ?? []).map { xf in
            let number = { (name: String) in xf[name].flatMap { Int($0) } ?? 0 }
            var style = fonts.indices.contains(number("fontId")) ? fonts[number("fontId")] : Workbook.Style()
            style.format = formats[number("numFmtId")] ?? "General"
            if fills.indices.contains(number("fillId")) { style.fill = fills[number("fillId")] }
            let alignment = xf.child("alignment")
            switch alignment?["horizontal"] {
            case "center", "centerContinuous": style.alignment = "center"
            case "left": style.alignment = "left"
            case "right": style.alignment = "right"
            default: break
            }
            style.wraps = ["1", "true"].contains(alignment?["wrapText"])
            return style
        }
        return found.isEmpty ? [Workbook.Style()] : found
    }
}

/// the shared string table, one entry at a time.
private final class StringsReader: SafeXML {
    var strings: [String] = []
    private var current = ""
    private var inText = false
    /// phonetic guides sit beside the text and are not part of it.
    private var phonetic = 0

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        switch name {
        case "si":
            current = ""
            if strings.count % 1000 == 0, Task.isCancelled { stop(parser, CancellationError()) }
        case "t": inText = phonetic == 0
        case "rPh": phonetic += 1
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "si":
            strings.append(current)
            if strings.count > XlsxParser.cellLimit { stop(parser, OfficeError.tooLarge) }
        case "t": inText = false
        case "rPh": phonetic -= 1
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // no cell holds more than this, so nothing longer is kept
        if inText, current.utf8.count < 1 << 17 { current += string }
    }
}

/// one worksheet, read as it streams past.
private final class SheetReader: SafeXML {
    var sheet: Workbook.Sheet
    var missing: [String: Int] = [:]
    var truncated = false
    private(set) var count = 0

    private let shared: [String]
    private let room: Int
    private var row = -1
    private var column = -1
    private var style = 0
    private var type = ""
    private var value = ""
    private var hasFormula = false
    private var collecting = false
    private var phonetic = 0

    init(name: String, shared: [String], room: Int) {
        sheet = Workbook.Sheet(name: name)
        self.shared = shared
        self.room = room
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        let number = { (key: String) in attributes[key].flatMap { Double($0) }.flatMap { $0.isFinite ? $0 : nil } }
        switch name {
        case "row":
            row = number("r").map { Int(max(1, min($0, 1_048_576))) - 1 } ?? row + 1
            column = -1
            if row % 500 == 0, Task.isCancelled { return stop(parser, CancellationError()) }
            guard row < 1_048_576 else { return }
            if ["1", "true"].contains(attributes["hidden"]) {
                sheet.heights[row] = 0
            } else if let height = number("ht"), ["1", "true"].contains(attributes["customHeight"]) {
                sheet.heights[row] = min(max(height * 4 / 3, 0), 600)
            }
        case "c":
            column = attributes["r"].flatMap { Self.place($0)?.column } ?? column + 1
            style = attributes["s"].flatMap { Int($0) } ?? 0
            style = max(0, min(style, Int(Int32.max)))
            type = attributes["t"] ?? "n"
            value = ""
            hasFormula = false
        case "v": collecting = true
        case "t": collecting = type == "inlineStr" && phonetic == 0
        case "rPh": phonetic += 1
        case "f": hasFormula = true
        case "col":
            guard let first = number("min"), let last = number("max"), first >= 1, last >= first,
                  first <= 16_384 else { return }
            // widths are in characters of the default font
            let width = ["1", "true"].contains(attributes["hidden"]) ? 0
                : number("width").map { min(max($0 * 7 + 5, 0), 1000).rounded() }
            guard let width else { return }
            // a range running to the last column sets the default, not thousands of entries
            let end = Int(min(last, 16_384))
            if end - Int(first) > 1000 {
                sheet.defaultWidth = max(width, 8)
            } else {
                for index in Int(first)...end { sheet.widths[index - 1] = width }
            }
        case "sheetFormatPr":
            if let height = number("defaultRowHeight") { sheet.defaultHeight = min(max(height * 4 / 3, 8), 200) }
        case "pane":
            guard attributes["state"]?.hasPrefix("frozen") == true else { return }
            // shortcut: a split larger than any screen is not a header, so it is capped
            sheet.frozenColumns = Int(min(max(number("xSplit") ?? 0, 0), 20))
            sheet.frozenRows = Int(min(max(number("ySplit") ?? 0, 0), 50))
        case "mergeCell":
            guard sheet.merges.count < 10_000, let ends = attributes["ref"]?.split(separator: ":"), ends.count == 2,
                  let from = Self.place(String(ends[0])), let to = Self.place(String(ends[1])),
                  from.row <= to.row, from.column <= to.column else { return }
            sheet.merges.append(.init(rows: from.row...to.row, columns: from.column...to.column))
        case "drawing": missing["Chart or image", default: 0] += 1
        case "conditionalFormatting": missing["Conditional format", default: 0] += 1
        case "pivotTableDefinition": missing["Pivot table", default: 0] += 1
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting, value.utf8.count < 1 << 17 { value += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "v", "t": collecting = false
        case "rPh": phonetic -= 1
        case "c": finish(parser)
        default: break
        }
    }

    private func finish(_ parser: XMLParser) {
        guard row >= 0, row < 1_048_576, column >= 0, column < 16_384 else { return }
        let kind: Workbook.Cell.Kind
        var raw = value
        switch type {
        case "s":
            guard let index = Int(value), shared.indices.contains(index) else { return }
            kind = .text
            raw = shared[index]
        case "str", "inlineStr", "d": kind = .text
        case "b": kind = .boolean
        case "e": kind = .error
        default: kind = .number
        }
        if raw.isEmpty {
            if hasFormula { missing["Formula without a saved result", default: 0] += 1 }
            // an empty cell still shows its fill
            guard style > 0 else { return }
        }
        guard count < room else {
            truncated = true
            return
        }
        count += 1
        sheet.add(.init(column: column, style: style, kind: raw.isEmpty ? .text : kind, raw: raw), row: row)
    }

    /// "B3" as zero based row and column.
    static func place(_ reference: String) -> (row: Int, column: Int)? {
        var column = 0, row = 0
        for byte in reference.utf8 {
            switch byte {
            case 65...90 where row == 0 && column <= 16_384: column = column * 26 + Int(byte - 64)
            case 48...57 where row <= 1_048_576: row = row * 10 + Int(byte - 48)
            case UInt8(ascii: "$"): continue
            default: return nil
            }
        }
        guard column >= 1, column <= 16_384, row >= 1, row <= 1_048_576 else { return nil }
        return (row - 1, column - 1)
    }
}
