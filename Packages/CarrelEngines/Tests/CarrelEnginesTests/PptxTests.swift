// SPDX-License-Identifier: GPL-3.0-only
//
//  PptxTests.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelEngines

final class PptxTests: XCTestCase {
    private static let names = "xmlns:p=\"urn:p\" xmlns:a=\"urn:a\" xmlns:r=\"urn:r\""

    private func relations(_ items: [(String, String, String)]) -> String {
        "<Relationships>" + items.map {
            "<Relationship Id=\"\($0.0)\" Type=\"http://x/relationships/\($0.1)\" Target=\"\($0.2)\"/>"
        }.joined() + "</Relationships>"
    }

    private func part(_ root: String, _ shapes: String, before: String = "", after: String = "",
                      attributes: String = "") -> String {
        "<p:\(root) \(Self.names) \(attributes)><p:cSld>\(before)<p:spTree>\(shapes)</p:spTree></p:cSld>\(after)</p:\(root)>"
    }

    private func transform(_ x: Int, _ y: Int, _ width: Int, _ height: Int, tag: String = "a:xfrm",
                           extra: String = "") -> String {
        let e = 12700
        return "<\(tag)><a:off x=\"\(x * e)\" y=\"\(y * e)\"/><a:ext cx=\"\(width * e)\" cy=\"\(height * e)\"/>\(extra)</\(tag)>"
    }

    private func shape(_ text: String, placeholder: String = "", properties: String = "") -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"1\" name=\"s\"/><p:nvPr>\(placeholder)</p:nvPr></p:nvSpPr>"
            + "<p:spPr>\(properties)</p:spPr><p:txBody><a:bodyPr/>\(text)</p:txBody></p:sp>"
    }

    private func line(_ text: String) -> String { "<a:p><a:r><a:t>\(text)</a:t></a:r></a:p>" }

    private func deck(_ slide: String, layout: String = "", master: String = "", styles: String = "",
                      notes: String? = nil) throws -> Pptx {
        var files = [
            ("_rels/.rels", relations([("m", "officeDocument", "ppt/presentation.xml")])),
            ("ppt/presentation.xml", "<p:presentation \(Self.names)><p:sldIdLst><p:sldId id=\"256\" r:id=\"s1\"/>"
                + "</p:sldIdLst><p:sldSz cx=\"9144000\" cy=\"6858000\"/></p:presentation>"),
            ("ppt/_rels/presentation.xml.rels", relations([("s1", "slide", "slides/slide1.xml")])),
            ("ppt/slides/slide1.xml", part("sld", slide)),
            ("ppt/slides/_rels/slide1.xml.rels", relations(
                [("l", "slideLayout", "../slideLayouts/l.xml"), ("i", "image", "../media/a.png")]
                    + (notes == nil ? [] : [("n", "notesSlide", "../notesSlides/n.xml")]))),
            ("ppt/slideLayouts/l.xml", part("sldLayout", layout)),
            ("ppt/slideLayouts/_rels/l.xml.rels", relations([("m", "slideMaster", "../slideMasters/m.xml")])),
            ("ppt/slideMasters/m.xml", part(
                "sldMaster", master,
                before: "<p:bg><p:bgPr><a:solidFill><a:schemeClr val=\"bg1\"/></a:solidFill></p:bgPr></p:bg>",
                after: "<p:clrMap bg1=\"lt1\" tx1=\"dk1\"/><p:txStyles>\(styles)</p:txStyles>")),
            ("ppt/slideMasters/_rels/m.xml.rels", relations([("t", "theme", "../theme/t.xml")])),
            ("ppt/theme/t.xml", "<a:theme \(Self.names)><a:themeElements><a:clrScheme>"
                + "<a:dk1><a:srgbClr val=\"000000\"/></a:dk1><a:lt1><a:srgbClr val=\"FFFFFF\"/></a:lt1>"
                + "<a:accent1><a:srgbClr val=\"FF0000\"/></a:accent1></a:clrScheme>"
                + "<a:fontScheme><a:majorFont><a:latin typeface=\"Big\"/></a:majorFont>"
                + "<a:minorFont><a:latin typeface=\"Small\"/></a:minorFont></a:fontScheme></a:themeElements></a:theme>"),
        ]
        if let notes { files.append(("ppt/notesSlides/n.xml", part("notes", notes))) }
        let data = files.map { ($0.0, Data($0.1.utf8)) }
            + [("ppt/media/a.png", Data([0x89, 0x50, 0x4E, 0x47, 1]))]
        return try Pptx.parse(zip(data, deflate: true))
    }

    func testPlaceholderInheritsPlaceAndStyle() throws {
        let master = shape("", placeholder: "<p:ph type=\"title\"/>", properties: transform(1, 2, 3, 4))
        let layout = shape("", placeholder: "<p:ph type=\"title\"/>", properties: transform(10, 20, 300, 40))
        let slide = shape(line("Hello"), placeholder: "<p:ph type=\"title\"/>")
        let styles = "<p:titleStyle><a:lvl1pPr algn=\"ctr\"><a:defRPr sz=\"4000\" b=\"1\">"
            + "<a:solidFill><a:schemeClr val=\"accent1\"/></a:solidFill></a:defRPr></a:lvl1pPr></p:titleStyle>"
        let deck = try deck(slide, layout: layout, master: master, styles: styles)

        XCTAssertEqual(deck.width, 720)
        XCTAssertEqual(deck.slides.count, 1)
        // the master's and layout's placeholders are not drawn themselves
        XCTAssertEqual(deck.slides[0].shapes.count, 1)
        let shape = deck.slides[0].shapes[0]
        XCTAssertEqual(shape.frame, CGRect(x: 10, y: 20, width: 300, height: 40))
        let paragraph = try XCTUnwrap(shape.text?.paragraphs.first)
        XCTAssertEqual(paragraph.alignment, .center)
        XCTAssertEqual(paragraph.runs[0].size, 40)
        XCTAssertTrue(paragraph.runs[0].bold)
        XCTAssertEqual(paragraph.runs[0].font, "Big")
        XCTAssertEqual(paragraph.runs[0].color, Pptx.Color(red: 1, green: 0, blue: 0))
        guard case .solid(let background) = deck.slides[0].background else { return XCTFail("no background") }
        XCTAssertEqual(background, Pptx.Color(red: 1, green: 1, blue: 1))
    }

    func testGroupsMapOntoTheSlide() throws {
        let child = "<a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"\(100 * 12700)\" cy=\"\(100 * 12700)\"/>"
        let slide = "<p:grpSp><p:grpSpPr>\(transform(50, 60, 200, 300, extra: child))</p:grpSpPr>"
            + shape(line("a"), properties: transform(10, 10, 20, 20)) + "</p:grpSp>"
        let shape = try deck(slide).slides[0].shapes[0]
        XCTAssertEqual(shape.frame, CGRect(x: 70, y: 90, width: 40, height: 60))
    }

    func testBulletsNumberingAndNotes() throws {
        let numbered = "<a:p><a:pPr><a:buAutoNum type=\"alphaLcParenR\"/></a:pPr><a:r><a:t>x</a:t></a:r></a:p>"
        let slide = shape(numbered + numbered, properties: transform(0, 0, 10, 10))
        let notes = shape(line("say this"), placeholder: "<p:ph type=\"body\" idx=\"1\"/>")
        let found = try deck(slide, notes: notes).slides[0]
        XCTAssertEqual(found.shapes[0].text?.paragraphs.compactMap { $0.bullet?.text }, ["a)", "b)"])
        XCTAssertEqual(found.notes, "say this")
        XCTAssertEqual(found.text, "x\nx")
    }

    func testPictureCropAndUnsupportedFrames() throws {
        let picture = "<p:pic><p:nvPicPr><p:cNvPr id=\"2\" name=\"p\"/><p:nvPr/></p:nvPicPr>"
            + "<p:blipFill><a:blip r:embed=\"i\"/><a:srcRect l=\"25000\"/></p:blipFill>"
            + "<p:spPr>\(transform(0, 0, 10, 10))</p:spPr></p:pic>"
        let chart = "<p:graphicFrame>\(transform(0, 0, 10, 10, tag: "p:xfrm"))<a:graphic>"
            + "<a:graphicData uri=\"http://x/chart\"/></a:graphic></p:graphicFrame>"
        let found = try deck(picture + chart)
        XCTAssertEqual(found.slides[0].shapes[0].picture?.left, 0.25)
        XCTAssertEqual(found.missing, ["Chart": 1])
        XCTAssertEqual(found.slides[0].text, "Chart not shown")
    }

    func testTableBecomesCells() throws {
        let cell = { (text: String) in "<a:tc><a:txBody><a:bodyPr/>\(self.line(text))</a:txBody><a:tcPr/></a:tc>" }
        let width = 100 * 12700, height = 30 * 12700
        let table = "<p:graphicFrame>\(transform(10, 10, 200, 60, tag: "p:xfrm"))<a:graphic><a:graphicData><a:tbl>"
            + "<a:tblGrid><a:gridCol w=\"\(width)\"/><a:gridCol w=\"\(width)\"/></a:tblGrid>"
            + "<a:tr h=\"\(height)\">\(cell("a"))\(cell("b"))</a:tr>"
            + "<a:tr h=\"\(height)\">\(cell("c"))\(cell("d"))</a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
        let shapes = try deck(table).slides[0].shapes
        XCTAssertEqual(shapes.count, 4)
        XCTAssertEqual(shapes[3].frame, CGRect(x: 110, y: 40, width: 100, height: 30))
    }

    func testShapesOffTheSlideAreDropped() throws {
        let slide = shape(line("seen"), properties: transform(-5, 0, 10, 10))
            + shape(line("parked"), properties: transform(0, 900, 10, 10))
        XCTAssertEqual(try deck(slide).slides[0].text, "seen")
    }

    func testRefusesOtherZips() {
        XCTAssertThrowsError(try Pptx.parse(zip([("a.txt", Data("a".utf8))]))) {
            XCTAssertEqual($0 as? OfficeError, .notOffice)
        }
    }
}
