// SPDX-License-Identifier: GPL-3.0-only
//
//  SpeechText.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// text as it should be read aloud, remembering where each part came from.
public struct SpeechText {
    public let text: String
    /// the source offset of every utf-16 unit in `text`.
    private let offsets: [Int]

    public init(_ source: String) {
        let string = source as NSString
        let whole = NSRange(location: 0, length: string.length)
        let edits = Self.rules.flatMap { rule, replacement in
            rule.matches(in: source, range: whole).map { (range: $0.range, replacement: replacement) }
        }.sorted { $0.range.location < $1.range.location }

        var units: [unichar] = []
        var offsets: [Int] = []
        var position = 0
        func keep(to end: Int) {
            while position < end {
                units.append(string.character(at: position))
                offsets.append(position)
                position += 1
            }
        }
        // a lone number is a page number only among other lines
        let isOneLine = !source.contains(where: \.isNewline)
        for edit in edits where !(isOneLine && edit.replacement == Self.pageNumber) {
            let end = NSMaxRange(edit.range)
            guard end > position else { continue }
            keep(to: edit.range.location)
            for unit in edit.replacement.utf16 where unit != 0 {
                units.append(unit)
                offsets.append(position)
            }
            position = end
        }
        keep(to: string.length)
        text = String(utf16CodeUnits: units, count: units.count)
        self.offsets = offsets
    }

    /// where a range of `text` sits in the source.
    public func source(_ range: NSRange) -> NSRange? {
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= offsets.count else { return nil }
        let start = offsets[range.location]
        return NSRange(location: start, length: offsets[NSMaxRange(range) - 1] - start + 1)
    }

    /// removed like any other, but told apart from the rest.
    private static let pageNumber = "\0"

    private static let rules: [(NSRegularExpression, String)] = [
        // lines that say nothing
        (#"^[ \t]*\d{1,4}[ \t]*$"#, pageNumber),
        (#"(?i)^[ \t]*page[ \t]+\d+[ \t]+of[ \t]+\d+[ \t]*$"#, ""),
        (#"^[ \t]*(```|~~~).*$"#, ""),
        (#"^[ \t]*([-*_=][ \t]*){3,}$"#, ""),
        (#"^[ \t]*\|?([ \t]*:?-+:?[ \t]*\|)+([ \t]*:?-+:?)?[ \t]*$"#, ""),
        // markdown markers
        (#"^[ \t]{0,3}#{1,6}[ \t]+"#, ""),
        (#"^[ \t]*(>[ \t]*)+"#, ""),
        (#"^[ \t>]*[-*+][ \t]+(\[[ xX]\][ \t]+)?"#, ""),
        (#"!?\[(?=[^\]\n]*\]\()"#, ""),
        (#"\]\([^)\n]*\)"#, ""),
        (#"(?<![\p{L}\p{N}])(\*+|_+)(?=\S)|(?<=\S)(\*+|_+)(?![\p{L}\p{N}])"#, ""),
        (#"~~|`"#, ""),
        (#"\|"#, " "),
        // addresses and latex
        (#"<?(https?://|www\.)[^\s<>()\]]*[^\s<>()\].,;:!?'"]>?"#, ""),
        (#"\\[A-Za-z]+\*?|\\[\[\]()]|\$\$|\$(?!\d)"#, " "),
        // lines wrapped by the page, not by the writer
        (#"(?<=\p{L})-\n(?=\p{Ll})"#, ""),
        (#"(?<=[\p{L}\p{N},;])\n(?=\p{Ll})"#, " "),
    ].map { pattern, replacement in
        (try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines), replacement)
    }
}
