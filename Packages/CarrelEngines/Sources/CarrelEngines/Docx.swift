// SPDX-License-Identifier: GPL-3.0-only
//
//  Docx.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// a word document as plain values: what it says, not how it was paged.
public struct Docx: Sendable {
    public indirect enum Block: Sendable {
        case paragraph(Paragraph)
        case table([Row])
    }

    public struct Paragraph: Sendable {
        /// 0 is the title, 1 to 9 the headings, nil body text.
        public var heading: Int?
        public var list: ListItem?
        public var alignment: String?
        public var rightToLeft = false
        public var content: [Inline] = []
    }

    public struct ListItem: Sendable, Equatable {
        public var level: Int
        public var ordered: Bool
        /// worked out here, as word's numbering restarts and nests in ways html lists can't.
        public var marker: String
    }

    public indirect enum Inline: Sendable {
        case text(String, Format)
        case image(Data, type: String, width: Int?, height: Int?, alt: String)
        case link(String, [Inline])
        case note(Int)
        case anchor(String)
        case lineBreak
        /// something carrel can't draw, by name.
        case missing(String)
    }

    public struct Format: Sendable, Equatable {
        public var bold = false, italic = false, underline = false, strikethrough = false
        public var superscript = false, `subscript` = false, capitals = false
        /// six hex digits.
        public var color: String?
        public var highlight: String?
    }

    public struct Row: Sendable {
        public var header = false
        public var cells: [Cell] = []
    }

    public struct Cell: Sendable {
        public var blocks: [Block] = []
        public var columns = 1
        public var rows = 1
        public var fill: String?
    }

    public var blocks: [Block] = []
    /// footnotes and endnotes, in the order they are referred to.
    public var notes: [[Block]] = []
    /// how many of each unsupported thing were left out.
    public var missing: [String: Int] = [:]

    public static func read(_ url: URL) throws -> Docx {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= OfficePackage.Limits().file else { throw OfficeError.tooLarge }
        return try parse(Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func parse(_ data: Data) throws -> Docx {
        var parser = try DocxParser(OfficePackage(data: data))
        return try parser.document()
    }
}
