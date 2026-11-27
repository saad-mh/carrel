// SPDX-License-Identifier: GPL-3.0-only
//
//  Numbering.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

/// list definitions, and how far each has counted.
struct Numbering {
    private struct Level {
        var format = "decimal"
        var text = ""
        var start = 1
    }

    private var definitions: [String: [Int: Level]] = [:]
    private var lists: [String: (definition: String, overrides: [Int: Int])] = [:]
    private var counts: [String: [Int: Int]] = [:]
    private var restarted: Set<String> = []

    init() {}

    init(_ node: XMLNode) {
        for definition in node.all("abstractNum") {
            guard let id = definition["abstractNumId"] else { continue }
            for level in definition.all("lvl") {
                guard let index = level["ilvl"].flatMap({ Int($0) }) else { continue }
                definitions[id, default: [:]][index] = Level(
                    format: level.child("numFmt")?["val"] ?? "decimal",
                    text: level.child("lvlText")?["val"] ?? "",
                    start: level.child("start")?["val"].flatMap { Int($0) } ?? 1)
            }
        }
        for list in node.all("num") {
            guard let id = list["numId"], let definition = list.child("abstractNumId")?["val"] else { continue }
            var overrides: [Int: Int] = [:]
            for override in list.all("lvlOverride") {
                if let level = override["ilvl"].flatMap({ Int($0) }),
                   let start = override.child("startOverride")?["val"].flatMap({ Int($0) }) {
                    overrides[level] = start
                }
            }
            lists[id] = (definition, overrides)
        }
    }

    /// nil when the paragraph is not really in a list.
    mutating func next(_ id: String, level: Int) -> Docx.ListItem? {
        let level = min(max(level, 0), 8)
        guard let list = lists[id], let levels = definitions[list.definition], let own = levels[level],
              own.format != "none" else { return nil }
        // lists sharing a definition count on, unless one asks to start again
        var count = counts[list.definition] ?? [:]
        if restarted.insert(id).inserted {
            for (index, start) in list.overrides { count[index] = start - 1 }
        }
        count[level] = (count[level] ?? own.start - 1) + 1
        for deeper in count.keys where deeper > level { count[deeper] = nil }
        counts[list.definition] = count

        if own.format == "bullet" {
            // bullets are often glyphs from a symbol font, which only that font can draw
            let drawable = own.text.unicodeScalars.allSatisfy { !(0xE000...0xF8FF).contains($0.value) && $0 != "o" }
            let marker = drawable && !own.text.isEmpty ? own.text : ["•", "◦", "▪"][level % 3]
            return Docx.ListItem(level: level, ordered: false, marker: marker)
        }
        var marker = own.text
        for index in 0...level {
            let part = levels[index] ?? Level()
            marker = marker.replacingOccurrences(
                of: "%\(index + 1)", with: Self.format(count[index] ?? part.start, as: part.format))
        }
        return Docx.ListItem(level: level, ordered: true, marker: marker)
    }

    static func format(_ number: Int, as format: String) -> String {
        switch format {
        case "lowerLetter", "upperLetter":
            guard number > 0 else { return "\(number)" }
            // word goes z, aa, bb
            let letter = Character(Unicode.Scalar(UInt8(97 + (number - 1) % 26)))
            let text = String(repeating: letter, count: min((number - 1) / 26 + 1, 8))
            return format == "upperLetter" ? text.uppercased() : text
        case "lowerRoman", "upperRoman":
            guard (1..<4000).contains(number) else { return "\(number)" }
            var left = number
            var text = ""
            for (value, numeral) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
                                     (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
                while left >= value {
                    text += numeral
                    left -= value
                }
            }
            return format == "upperRoman" ? text.uppercased() : text
        default:
            return "\(number)"
        }
    }
}
