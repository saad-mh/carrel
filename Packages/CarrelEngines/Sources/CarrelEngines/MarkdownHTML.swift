// SPDX-License-Identifier: GPL-3.0-only
//
//  MarkdownHTML.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Markdown

/// markdown as html that is safe to show: text is escaped, raw html is shown rather than run,
/// and only a few link schemes survive.
public enum MarkdownHTML {
    /// `image` turns a source in the note into something loadable, or nil to show the alt text.
    public static func body(_ markdown: String, image: (String) -> String? = { _ in nil }) -> String {
        withoutActuallyEscaping(image) { image in
            var renderer = Renderer(image: image)
            return renderer.visit(Document(parsing: markdown, options: .disableSmartOpts))
        }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func isSafe(link: String) -> Bool {
        ["http:", "https:", "mailto:"].contains { link.lowercased().hasPrefix($0) }
    }
}

private struct Renderer: MarkupVisitor {
    let image: (String) -> String?

    mutating func defaultVisit(_ markup: any Markup) -> String {
        markup.children.map { visit($0) }.joined()
    }

    private mutating func wrap(_ tag: String, _ markup: any Markup, _ attributes: String = "") -> String {
        "<\(tag)\(attributes)>\(defaultVisit(markup))</\(tag)>"
    }

    mutating func visitText(_ text: Text) -> String { MarkdownHTML.escape(text.string) }
    mutating func visitParagraph(_ paragraph: Paragraph) -> String { wrap("p", paragraph) + "\n" }
    mutating func visitHeading(_ heading: Heading) -> String { wrap("h\(heading.level)", heading) + "\n" }
    mutating func visitEmphasis(_ emphasis: Emphasis) -> String { wrap("em", emphasis) }
    mutating func visitStrong(_ strong: Strong) -> String { wrap("strong", strong) }
    mutating func visitStrikethrough(_ strikethrough: Strikethrough) -> String { wrap("del", strikethrough) }
    mutating func visitBlockQuote(_ quote: BlockQuote) -> String { wrap("blockquote", quote) + "\n" }
    mutating func visitUnorderedList(_ list: UnorderedList) -> String { wrap("ul", list) + "\n" }
    mutating func visitOrderedList(_ list: OrderedList) -> String {
        wrap("ol", list, list.startIndex == 1 ? "" : " start=\"\(list.startIndex)\"") + "\n"
    }
    mutating func visitListItem(_ item: ListItem) -> String {
        guard let checkbox = item.checkbox else { return wrap("li", item) }
        let checked = checkbox == .checked ? " checked" : ""
        return "<li class=\"task\"><input type=\"checkbox\" disabled\(checked)>\(defaultVisit(item))</li>"
    }

    mutating func visitInlineCode(_ code: InlineCode) -> String { "<code>\(MarkdownHTML.escape(code.code))</code>" }
    mutating func visitCodeBlock(_ block: CodeBlock) -> String {
        "<pre><code>\(MarkdownHTML.escape(block.code))</code></pre>\n"
    }
    mutating func visitHTMLBlock(_ html: HTMLBlock) -> String { "<pre>\(MarkdownHTML.escape(html.rawHTML))</pre>\n" }
    mutating func visitInlineHTML(_ html: InlineHTML) -> String { MarkdownHTML.escape(html.rawHTML) }
    mutating func visitSymbolLink(_ link: SymbolLink) -> String {
        "<code>\(MarkdownHTML.escape(link.destination ?? ""))</code>"
    }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) -> String { "\n" }
    mutating func visitLineBreak(_ lineBreak: LineBreak) -> String { "<br>\n" }
    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) -> String { "<hr>\n" }

    mutating func visitLink(_ link: Link) -> String {
        guard let destination = link.destination, MarkdownHTML.isSafe(link: destination) else {
            return defaultVisit(link)
        }
        return wrap("a", link, " href=\"\(MarkdownHTML.escape(destination))\"")
    }

    mutating func visitImage(_ node: Image) -> String {
        let alt = MarkdownHTML.escape(node.plainText)
        guard let source = node.source, let loaded = image(source) else { return alt }
        return "<img src=\"\(MarkdownHTML.escape(loaded))\" alt=\"\(alt)\">"
    }

    private mutating func row(_ cells: some Sequence<Table.Cell>, _ tag: String,
                              _ alignments: [Table.ColumnAlignment?]) -> String {
        var html = "<tr>"
        for (index, cell) in cells.enumerated() {
            var style = ""
            if index < alignments.count, let alignment = alignments[index] {
                style = " style=\"text-align:\(alignment)\""
            }
            html += wrap(tag, cell, style)
        }
        return html + "</tr>\n"
    }

    mutating func visitTable(_ table: Table) -> String {
        let alignments = table.columnAlignments
        let head = row(table.head.cells, "th", alignments)
        var body = ""
        for line in table.body.rows { body += row(line.cells, "td", alignments) }
        return "<table>\n<thead>\(head)</thead>\n<tbody>\(body)</tbody>\n</table>\n"
    }
}
