// SPDX-License-Identifier: GPL-3.0-only
//
//  Fuzzy.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// matches a few typed letters against file paths.
public enum Fuzzy {
    /// a path folded once, so each keystroke only compares bytes.
    public struct Item: Sendable {
        public let url: URL
        /// what is shown and matched, such as `Biology/week 1.pdf`.
        public let label: String
        let key: [UInt8]
        let name: Int

        public init(url: URL, label: String) {
            self.url = url
            self.label = label
            key = Fuzzy.fold(label)
            name = key.lastIndex(of: UInt8(ascii: "/")).map { $0 + 1 } ?? 0
        }
    }

    static func fold(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8)
    }

    /// best first. every word of the query has to match; an empty query matches nothing.
    public static func search(_ query: String, in items: [Item], limit: Int = 50) -> [Item] {
        let words = query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }
        guard !words.isEmpty else { return [] }
        var hits: [(score: Int, item: Item)] = []
        next: for item in items {
            var total = 0
            for word in words {
                guard let score = score(word, item) else { continue next }
                total += score
            }
            hits.append((total, item))
        }
        hits.sort { ($0.score, $0.item.key.count, $0.item.label) < ($1.score, $1.item.key.count, $1.item.label) }
        return hits.prefix(limit).map(\.item)
    }

    /// lower is better: in the name, then in the path, then scattered letters.
    private static func score(_ word: [UInt8], _ item: Item) -> Int? {
        let name = item.key[item.name...]
        if let at = find(word, in: name) {
            if at == name.startIndex { return 0 }
            return " -_.(".utf8.contains(name[at - 1]) ? 1_000 : 2_000
        }
        if find(word, in: item.key[...]) != nil { return 3_000 }
        if let gaps = scattered(word, in: name) { return 4_000 + min(gaps, 999) }
        if let gaps = scattered(word, in: item.key[...]) { return 5_000 + min(gaps, 999) }
        return nil
    }

    private static func find(_ word: [UInt8], in text: ArraySlice<UInt8>) -> Int? {
        guard let first = word.first, text.count >= word.count else { return nil }
        for start in text.startIndex...(text.endIndex - word.count)
        where text[start] == first && text[start..<start + word.count].elementsEqual(word) {
            return start
        }
        return nil
    }

    /// how many letters lie between the matched ones, or nil if they don't all appear in order.
    private static func scattered(_ word: [UInt8], in text: ArraySlice<UInt8>) -> Int? {
        var at = text.startIndex
        var gaps = 0
        for (index, byte) in word.enumerated() {
            guard let found = text[at...].firstIndex(of: byte) else { return nil }
            if index > 0 { gaps += found - at }
            at = found + 1
        }
        return gaps
    }
}
