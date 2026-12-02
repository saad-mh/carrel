// SPDX-License-Identifier: GPL-3.0-only
//
//  Revision.swift
//  CarrelServices
//
//  Created by Saad on 03/12/26.
//

import Foundation

/// a pdf's marks laid out as a markdown note, for revising from.
public enum Revision {
    /// one mark: highlighted text, a sticky note, or both.
    public struct Excerpt: Equatable {
        public var page: String
        public var quote: String?
        public var note: String?

        public init(page: String, quote: String? = nil, note: String? = nil) {
            self.page = page
            self.quote = quote
            self.note = note
        }
    }

    /// excerpts keep the order given, grouped under their page.
    public static func markdown(title: String, _ excerpts: [Excerpt]) -> String {
        var out = "# \(title)\n"
        var page: String?
        for excerpt in excerpts {
            if excerpt.page != page {
                page = excerpt.page
                out += "\n## Page \(excerpt.page)\n"
            }
            out += "\n"
            // one quote line per source line, or the rest would leave the quote
            if let quote = excerpt.quote {
                out += quote.split(whereSeparator: \.isNewline).map { "> \($0)\n" }.joined()
            }
            if let note = excerpt.note, !note.isEmpty {
                if excerpt.quote != nil { out += "\n" }
                out += "- \(note.replacingOccurrences(of: "\n", with: " "))\n"
            }
        }
        return out
    }
}
