// SPDX-License-Identifier: GPL-3.0-only
//
//  DocxHTML.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// a word document as the body of a reading view. everything from the file is escaped.
public enum DocxHTML {
    public static func body(_ document: Docx) -> String {
        var html = "<div class=\"docx\">\(blocks(document.blocks))"
        if !document.notes.isEmpty {
            html += "<hr><ol class=\"notes\">"
            for (index, note) in document.notes.enumerated() {
                html += "<li id=\"note-\(index + 1)\">\(blocks(note))</li>"
            }
            html += "</ol>"
        }
        return html + "</div>"
    }

    private static func blocks(_ blocks: [Docx.Block]) -> String {
        var html = ""
        /// the tag of each list still open, outermost first.
        var open: [String] = []
        func close(to depth: Int) {
            while open.count > depth { html += "</li></\(open.removeLast())>" }
        }
        for block in blocks {
            if case .paragraph(let paragraph) = block, paragraph.heading == nil, let item = paragraph.list {
                let tag = item.ordered ? "ol" : "ul"
                close(to: item.level + 1)
                if open.count == item.level + 1 {
                    if open.last == tag { html += "</li>" } else { close(to: item.level) }
                }
                // a list may start deep, so the levels above get empty items
                while open.count < item.level {
                    html += "<ul><li style=\"list-style:none\">"
                    open.append("ul")
                }
                if open.count == item.level {
                    html += "<\(tag)>"
                    open.append(tag)
                }
                let marker = item.marker.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                    .components(separatedBy: .newlines).joined()
                let style = "list-style-type:'\(marker) ';" + alignment(paragraph)
                html += "<li\(direction(paragraph)) style=\"\(MarkdownHTML.escape(style))\">"
                html += inlines(paragraph.content)
                continue
            }
            close(to: 0)
            switch block {
            case .paragraph(let paragraph): html += self.paragraph(paragraph)
            case .table(let rows): html += table(rows)
            }
        }
        close(to: 0)
        return html
    }

    private static func alignment(_ paragraph: Docx.Paragraph) -> String {
        paragraph.alignment.map { "text-align:\($0)" } ?? ""
    }

    private static func direction(_ paragraph: Docx.Paragraph) -> String {
        paragraph.rightToLeft ? " dir=\"rtl\"" : ""
    }

    private static func paragraph(_ paragraph: Docx.Paragraph) -> String {
        let tag = paragraph.heading.map { "h\(min(max($0, 1), 6))" } ?? "p"
        var attributes = paragraph.heading == 0 ? " class=\"title\"" : ""
        attributes += direction(paragraph)
        if paragraph.alignment != nil { attributes += " style=\"\(alignment(paragraph))\"" }
        // numbered headings keep their numbers
        let number = paragraph.list.map { MarkdownHTML.escape($0.marker) + " " } ?? ""
        let content = number + inlines(paragraph.content)
        // empty paragraphs are how word documents space things out
        return "<\(tag)\(attributes)>\(content.isEmpty ? "<br>" : content)</\(tag)>"
    }

    private static func table(_ rows: [Docx.Row]) -> String {
        var html = "<table>"
        for row in rows {
            let tag = row.header ? "th" : "td"
            html += "<tr>"
            for cell in row.cells {
                var attributes = cell.columns > 1 ? " colspan=\"\(cell.columns)\"" : ""
                if cell.rows > 1 { attributes += " rowspan=\"\(cell.rows)\"" }
                if let fill = cell.fill { attributes += " class=\"fill\" style=\"background:#\(fill)\"" }
                html += "<\(tag)\(attributes)>\(blocks(cell.blocks))</\(tag)>"
            }
            html += "</tr>"
        }
        return html + "</table>"
    }

    private static func inlines(_ content: [Docx.Inline]) -> String {
        content.map(inline).joined()
    }

    private static func inline(_ inline: Docx.Inline) -> String {
        switch inline {
        case .text(let text, let format):
            return self.text(text, format)
        case .image(let data, let type, let width, let height, let alt):
            var attributes = " alt=\"\(MarkdownHTML.escape(alt))\""
            if let width, width > 0 { attributes += " width=\"\(width)\"" }
            if let height, height > 0 { attributes += " height=\"\(height)\"" }
            return "<img src=\"data:\(type);base64,\(data.base64EncodedString())\"\(attributes)>"
        case .link(let target, let content):
            let href: String
            if target.hasPrefix("#") {
                href = "#" + (target.dropFirst().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            } else if MarkdownHTML.isSafe(link: target) {
                href = target
            } else {
                return inlines(content)
            }
            return "<a href=\"\(MarkdownHTML.escape(href))\">\(inlines(content))</a>"
        case .note(let number):
            return "<sup><a href=\"#note-\(number)\">\(number)</a></sup>"
        case .anchor(let name):
            return "<a id=\"\(MarkdownHTML.escape(name))\"></a>"
        case .lineBreak:
            return "<br>"
        case .missing(let name):
            return "<span class=\"missing\">\(MarkdownHTML.escape(name)) not shown</span>"
        }
    }

    private static func text(_ text: String, _ format: Docx.Format) -> String {
        var html = MarkdownHTML.escape(text)
        let tags = [(format.bold, "strong"), (format.italic, "em"), (format.underline, "u"),
                    (format.strikethrough, "s"), (format.superscript, "sup"), (format.subscript, "sub")]
        for (on, tag) in tags where on { html = "<\(tag)>\(html)</\(tag)>" }

        var classes: [String] = []
        var style = ""
        if let highlight = format.highlight {
            classes.append("fill")
            style += "background:#\(highlight);"
        }
        if let color = format.color {
            classes.append("ink")
            style += "--ink:#\(color);"
        }
        if format.capitals { style += "text-transform:uppercase;" }
        guard !style.isEmpty else { return html }
        let name = classes.isEmpty ? "" : " class=\"\(classes.joined(separator: " "))\""
        return "<span\(name) style=\"\(style)\">\(html)</span>"
    }
}
