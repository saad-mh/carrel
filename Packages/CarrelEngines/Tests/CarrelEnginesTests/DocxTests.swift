// SPDX-License-Identifier: GPL-3.0-only
//
//  DocxTests.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelEngines

final class DocxTests: XCTestCase {
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])

    private static func relations(_ items: [(String, String, String, Bool)]) -> String {
        "<Relationships>" + items.map { id, type, target, external in
            "<Relationship Id=\"\(id)\" Type=\"http://x/relationships/\(type)\" Target=\"\(target)\""
                + (external ? " TargetMode=\"External\"" : "") + "/>"
        }.joined() + "</Relationships>"
    }

    private func document(_ body: String, styles: String = "", numbering: String = "",
                          footnotes: String = "", links: [(String, String)] = []) throws -> Docx {
        let w = "xmlns:w=\"urn:w\" xmlns:r=\"urn:r\" xmlns:a=\"urn:a\" xmlns:wp=\"urn:wp\" xmlns:m=\"urn:m\""
        var relations: [(String, String, String, Bool)] = [
            ("s", "styles", "styles.xml", false), ("n", "numbering", "numbering.xml", false),
            ("f", "footnotes", "footnotes.xml", false), ("img", "image", "media/a.png", false),
            ("emf", "image", "media/a.emf", false),
        ]
        relations += links.map { ($0.0, "hyperlink", $0.1, true) }
        let files = [
            ("_rels/.rels", Self.relations([("d", "officeDocument", "word/document.xml", false)])),
            ("word/document.xml", "<w:document \(w)><w:body>\(body)</w:body></w:document>"),
            ("word/_rels/document.xml.rels", Self.relations(relations)),
            ("word/styles.xml", "<w:styles \(w)>\(styles)</w:styles>"),
            ("word/numbering.xml", "<w:numbering \(w)>\(numbering)</w:numbering>"),
            ("word/footnotes.xml", "<w:footnotes \(w)>\(footnotes)</w:footnotes>"),
        ].map { ($0.0, Data($0.1.utf8)) }
        return try Docx.parse(zip(files + [("word/media/a.png", Self.png), ("word/media/a.emf", Data([1]))],
                                  deflate: true))
    }

    private func html(_ body: String, styles: String = "", numbering: String = "",
                      footnotes: String = "", links: [(String, String)] = []) throws -> String {
        DocxHTML.body(try document(body, styles: styles, numbering: numbering, footnotes: footnotes, links: links))
            .replacingOccurrences(of: "<div class=\"docx\">", with: "")
            .replacingOccurrences(of: "</div>", with: "")
    }

    private func run(_ text: String, _ properties: String = "") -> String {
        "<w:r><w:rPr>\(properties)</w:rPr><w:t xml:space=\"preserve\">\(text)</w:t></w:r>"
    }

    func testHeadingsAndFormatting() throws {
        let styles = """
        <w:style w:styleId="T"><w:name w:val="Title"/></w:style>
        <w:style w:styleId="H"><w:name w:val="heading 2"/><w:rPr><w:b/></w:rPr></w:style>
        <w:style w:styleId="Mine"><w:basedOn w:val="H"/></w:style>
        <w:style w:styleId="Loop"><w:basedOn w:val="Loop"/><w:rPr><w:i/></w:rPr></w:style>
        """
        func styled(_ id: String, _ text: String) -> String {
            "<w:p><w:pPr><w:pStyle w:val=\"\(id)\"/></w:pPr>\(run(text))</w:p>"
        }
        let body = styled("T", "a") + styled("Mine", "b") + styled("Loop", "c")
            + "<w:p>\(run("d ", "<w:b/><w:i w:val=\"0\"/>"))\(run("e", "<w:color w:val=\"C00000\"/>"))</w:p><w:p/>"
        XCTAssertEqual(try html(body, styles: styles), "<h1 class=\"title\">a</h1><h2>b</h2><p><em>c</em></p>"
            + "<p><strong>d </strong><span class=\"ink\" style=\"--ink:#C00000;\">e</span></p><p><br></p>")
    }

    func testListsNestAndCountOn() throws {
        let numbering = """
        <w:abstractNum w:abstractNumId="0">
          <w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl>
          <w:lvl w:ilvl="1"><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%1.%2)"/></w:lvl>
        </w:abstractNum>
        <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
        <w:num w:numId="2"><w:abstractNumId w:val="0"/>
          <w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>
        """
        func item(_ text: String, _ level: Int, list: Int = 1) -> String {
            "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(list)\"/></w:numPr></w:pPr>"
                + run(text) + "</w:p>"
        }
        let body = item("a", 0) + item("b", 1) + item("c", 1) + "<w:p>\(run("x"))</w:p>" + item("d", 0)
            + item("e", 0, list: 2)
        let li = { (marker: String) in "<li style=\"list-style-type:'\(marker) ';\">" }
        XCTAssertEqual(try html(body, numbering: numbering),
                       "<ol>\(li("1."))a<ol>\(li("1.a)"))b</li>\(li("1.b)"))c</li></ol></li></ol>"
                       + "<p>x</p><ol>\(li("2."))d</li>\(li("1."))e</li></ol>")
        XCTAssertEqual(Numbering.format(4, as: "upperRoman"), "IV")
        XCTAssertEqual(Numbering.format(28, as: "lowerLetter"), "bb")
    }

    func testMergedCells() throws {
        func cell(_ text: String, _ properties: String = "") -> String {
            "<w:tc><w:tcPr>\(properties)</w:tcPr><w:p>\(run(text))</w:p></w:tc>"
        }
        let body = "<w:tbl><w:tr>\(cell("a", "<w:vMerge w:val=\"restart\"/>"))\(cell("b"))\(cell("c"))</w:tr>"
            + "<w:tr>\(cell("", "<w:vMerge/>"))\(cell("d", "<w:gridSpan w:val=\"2\"/>"))</w:tr></w:tbl>"
        XCTAssertEqual(try html(body), "<table><tr><td rowspan=\"2\"><p>a</p></td><td><p>b</p></td>"
            + "<td><p>c</p></td></tr><tr><td colspan=\"2\"><p>d</p></td></tr></table>")
    }

    func testTrackedChangesLinksAndNotes() throws {
        let footnotes = "<w:footnote w:id=\"2\"><w:p>\(run("why"))</w:p></w:footnote>"
        let body = "<w:p><w:ins>\(run("new"))</w:ins><w:del><w:r><w:delText>old</w:delText></w:r></w:del>"
            + "<w:hyperlink r:id=\"web\">\(run("web"))</w:hyperlink>"
            + "<w:hyperlink r:id=\"bad\">\(run("bad"))</w:hyperlink>"
            + "<w:hyperlink w:anchor=\"top\">\(run("up"))</w:hyperlink>"
            + "<w:r><w:footnoteReference w:id=\"2\"/></w:r></w:p>"
        XCTAssertEqual(
            try html(body, footnotes: footnotes,
                     links: [("web", "https://example.com"), ("bad", "file:///etc/passwd")]),
            "<p>new<a href=\"https://example.com\">web</a>bad<a href=\"#top\">up</a>"
            + "<sup><a href=\"#note-1\">1</a></sup></p><hr><ol class=\"notes\"><li id=\"note-1\"><p>why</p></li></ol>")
    }

    func testImagesAndPlaceholders() throws {
        func drawing(_ inside: String) -> String { "<w:r><w:drawing><wp:inline>\(inside)</wp:inline></w:drawing></w:r>" }
        func picture(_ id: String) -> String {
            drawing("<wp:extent cx=\"95250\" cy=\"190500\"/><a:blip r:embed=\"\(id)\"/>")
        }
        let body = "<w:p>\(picture("img"))\(picture("emf"))"
            + drawing("<a:graphicData uri=\"http://x/drawingml/2006/chart\"/>")
            + "<m:oMath/></w:p>"
        let result = try document(body)
        XCTAssertEqual(result.missing, ["Image": 1, "Chart": 1, "Equation": 1])
        let page = DocxHTML.body(result)
        XCTAssertTrue(page.contains("data:image/png;base64,\(Self.png.base64EncodedString())"))
        XCTAssertTrue(page.contains("width=\"10\" height=\"20\""))
        XCTAssertTrue(page.contains("Chart not shown"))
    }

    func testNothingFromTheFileBecomesMarkup() throws {
        let body = "<w:p><w:bookmarkStart w:name=\"&quot;&gt;&lt;script&gt;\"/>"
            + run("&lt;img src=x&gt;", "<w:color w:val=\"red;x:y\"/>") + "</w:p>"
        let page = try html(body)
        XCTAssertFalse(page.contains("<script"))
        XCTAssertFalse(page.contains("<img"))
        XCTAssertFalse(page.contains("x:y"))
    }

    func testOtherZipsAreRefused() {
        XCTAssertThrowsError(try Docx.parse(zip([("a.txt", Data("a".utf8))]))) {
            XCTAssertEqual($0 as? OfficeError, .notOffice)
        }
    }
}
