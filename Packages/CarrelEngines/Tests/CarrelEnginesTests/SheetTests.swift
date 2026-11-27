// SPDX-License-Identifier: GPL-3.0-only
//
//  SheetTests.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelEngines

final class SheetTests: XCTestCase {
    private func relations(_ items: [(String, String, String)]) -> String {
        "<Relationships>" + items.map { id, type, target in
            "<Relationship Id=\"\(id)\" Type=\"http://x/relationships/\(type)\" Target=\"\(target)\"/>"
        }.joined() + "</Relationships>"
    }

    private func workbook(_ sheet: String, styles: String = "", strings: String = "",
                          properties: String = "") throws -> Workbook {
        let files = [
            ("_rels/.rels", relations([("d", "officeDocument", "xl/workbook.xml")])),
            ("xl/workbook.xml", "<workbook xmlns:r=\"urn:r\">\(properties)<sheets>"
                + "<sheet name=\"One\" sheetId=\"7\" r:id=\"a\"/>"
                + "<sheet name=\"Secret\" sheetId=\"8\" state=\"hidden\" r:id=\"a\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", relations([("a", "worksheet", "worksheets/sheet1.xml"),
                                                      ("s", "styles", "styles.xml"),
                                                      ("t", "sharedStrings", "sharedStrings.xml")])),
            ("xl/worksheets/sheet1.xml", "<worksheet>\(sheet)</worksheet>"),
            ("xl/styles.xml", "<styleSheet>\(styles)</styleSheet>"),
            ("xl/sharedStrings.xml", "<sst>\(strings)</sst>"),
        ]
        return try Workbook.parse(zip(files.map { ($0.0, Data($0.1.utf8)) }, deflate: true))
    }

    func testCellsAndLayout() throws {
        let sheet = """
        <sheetViews><sheetView><pane xSplit="1" ySplit="2" state="frozen"/></sheetView></sheetViews>
        <cols><col min="2" max="3" width="20"/><col min="4" max="4" hidden="1"/></cols>
        <sheetData>
          <row r="1" ht="30" customHeight="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="b"><v>1</v></c></row>
          <row r="3"><c r="B3" s="1"><f>A1</f><v>45658</v></c><c t="inlineStr"><is><t>in</t></is></c>
            <c r="D3" t="e"><v>#DIV/0!</v></c><c r="E3"><f>1+1</f></c></row>
        </sheetData>
        <mergeCells><mergeCell ref="A1:B2"/><mergeCell ref="nonsense"/></mergeCells>
        <drawing r:id="x" xmlns:r="urn:r"/>
        """
        let styles = """
        <numFmts><numFmt numFmtId="164" formatCode="yyyy-mm-dd"/></numFmts>
        <fonts><font/><font><b/><color rgb="FFC00000"/></font></fonts>
        <fills><fill/><fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/></patternFill></fill></fills>
        <cellXfs><xf/><xf numFmtId="164" fontId="1" fillId="1"><alignment horizontal="center"/></xf></cellXfs>
        """
        let strings = "<si><r><t>hel</t></r><r><t>lo</t></r><rPh><t>no</t></rPh></si>"
        let book = try workbook(sheet, styles: styles, strings: strings)

        XCTAssertEqual(book.sheets.map(\.name), ["One"])
        let one = book.sheets[0]
        let shown = { (row: Int, column: Int) in one.cell(row: row, column: column).map(book.text) }
        XCTAssertEqual(shown(0, 0), "hello")
        XCTAssertEqual(shown(0, 2), "TRUE")
        XCTAssertEqual(shown(2, 1), "2025-01-01")
        XCTAssertEqual(shown(2, 2), "in")
        XCTAssertEqual(shown(2, 3), "#DIV/0!")
        XCTAssertNil(shown(1, 0))
        XCTAssertEqual(one.columnCount, 4)
        XCTAssertEqual(one.widths, [1: 145, 2: 145, 3: 0])
        XCTAssertEqual(one.heights, [0: 40])
        XCTAssertEqual([one.frozenRows, one.frozenColumns], [2, 1])
        XCTAssertEqual(one.merges, [.init(rows: 0...1, columns: 0...1)])
        XCTAssertEqual(book.missing, ["Chart or image": 1, "Formula without a saved result": 1])
        let style = book.style(one.cell(row: 2, column: 1)!)
        XCTAssertEqual([style.color, style.fill, style.alignment], ["C00000", "FFFF00", "center"])
        XCTAssertTrue(style.bold)
    }

    func testHostilePlacesAreDropped() throws {
        let book = try workbook("""
        <sheetData><row r="99999999999999999999"><c r="ZZZZZZZZ1"><v>1</v></c></row>
        <row r="2"><c r="B2"><v>2</v></c><c r="A2"><v>1</v></c><c r="B2"><v>3</v></c></row></sheetData>
        <cols><col min="1" max="1e300" width="1e300"/></cols>
        """)
        XCTAssertEqual(book.sheets[0].rows[1].map(\.raw), ["1", "3"])
        XCTAssertLessThanOrEqual(book.sheets[0].rows.count, 1_048_576)
    }

    func testEntitiesAreRefused() {
        let bomb = "<!DOCTYPE x [<!ENTITY a \"aaaa\">]><worksheet/>"
        XCTAssertThrowsError(try Workbook.parse(zip([
            ("xl/workbook.xml", Data("<workbook><sheets><sheet id=\"a\"/></sheets></workbook>".utf8)),
            ("xl/_rels/workbook.xml.rels", Data(relations([("a", "worksheet", "s.xml")]).utf8)),
            ("xl/s.xml", Data(bomb.utf8)),
        ]))) { XCTAssertEqual($0 as? OfficeError, .damaged) }
    }

    func testNumberFormats() {
        let cases: [(Double, String, String)] = [
            (1234.5, "General", "1234.5"), (3, "General", "3"), (0.1 + 0.2, "General", "0.3"),
            (1234567.891, "#,##0.00", "1,234,567.89"), (5, "000", "005"), (0.5, "#.##", ".5"),
            (0.256, "0.0%", "25.6%"), (-1234, "#,##0;(#,##0)", "(1,234)"), (-2, "0.00", "-2.00"),
            (-0.001, "0.00", "0.00"), (0, "0;-0;\"–\"", "–"), (12, "\"$\"#,##0", "$12"),
            (9.5, "[$€-407]#,##0.00", "€9.50"), (1_500_000, "#,##0.0,,\"M\"", "1.5M"),
            (12345, "0.00E+00", "1.23E+04"), (1.5, "# ?/?", "1.5"), (7, "[Red]0 \"kg\"", "7 kg"),
            (45658.75, "m/d/yyyy h:mm", "1/1/2025 18:00"), (45658, "dddd d mmmm yy", "Wednesday 1 January 25"),
            (0.5625, "h:mm:ss AM/PM", "1:30:00 PM"), (1.5, "[h]:mm", "36:00"), (59, "yyyy-mm-dd", "1900-02-28"),
            (60, "yyyy-mm-dd", "1900-02-29"), (61, "yyyy-mm-dd", "1900-03-01"), (-1, "yyyy", "-1"),
            (0.00131, "mm:ss.0", "01:53.2"),
        ]
        for (value, code, expected) in cases {
            XCTAssertEqual(NumberFormat.string(value, code), expected, "\(value) as \(code)")
        }
        XCTAssertEqual(NumberFormat.string(0, "yyyy-mm-dd", date1904: true), "1904-01-01")
        XCTAssertEqual(Workbook.columnName(0), "A")
        XCTAssertEqual(Workbook.columnName(701), "ZZ")
        XCTAssertEqual(Workbook.columnName(702), "AAA")
    }

    func testDelimitedText() throws {
        let book = try Delimited.parse("a;\"b;c\";007\r\n\r\n\"say \"\"hi\"\"\ntwice\";;x", name: "f")
        XCTAssertEqual(book.sheets[0].rows.map { $0.map(\.raw) },
                       [["a", "b;c", "007"], [], ["say \"hi\"\ntwice", "x"]])
        XCTAssertEqual(book.sheets[0].rows[2].map(\.column), [0, 2])
        XCTAssertEqual(book.sheets[0].columnCount, 3)
        XCTAssertEqual(Delimited.separator(of: "a\tb\tc,d"), "\t")
        XCTAssertEqual(Delimited.separator(of: "one column"), ",")
        XCTAssertEqual(try Delimited.parse("", name: "f").sheets[0].rows.count, 0)
    }
}
