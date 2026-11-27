// SPDX-License-Identifier: GPL-3.0-only
//
//  MarkdownHTMLTests.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelEngines

final class MarkdownHTMLTests: XCTestCase {
    private func html(_ markdown: String) -> String { MarkdownHTML.body(markdown) }

    func testBlocks() {
        XCTAssertEqual(html("# Title"), "<h1>Title</h1>\n")
        XCTAssertEqual(html("a **b** *c* ~~d~~"), "<p>a <strong>b</strong> <em>c</em> <del>d</del></p>\n")
        XCTAssertTrue(html("- [x] done\n- [ ] todo").contains("disabled checked>"))
        XCTAssertTrue(html("3. c").hasPrefix("<ol start=\"3\">"))
        let table = html("| a | b |\n| :- | -: |\n| 1 | 2 |")
        XCTAssertTrue(table.contains("<th style=\"text-align:left\">a</th>"))
        XCTAssertTrue(table.contains("<td style=\"text-align:right\">2</td>"))
    }

    func testNothingRuns() {
        XCTAssertFalse(html("<script>alert(1)</script>").contains("<script"))
        XCTAssertFalse(html("a <img src=x onerror=alert(1)> b").contains("<img"))
        XCTAssertFalse(html("`<b>` and \\<i>").contains("<b>"))
        XCTAssertFalse(html("[x](javascript:alert(1))").contains("href"))
        XCTAssertFalse(html("[x](file:///etc/passwd)").contains("href"))
        XCTAssertTrue(html("[x](https://example.com/?a=\"b)").contains("href=\"https://example.com/?a=&quot;b\""))
    }

    func testImagesComeOnlyFromTheCaller() {
        XCTAssertEqual(html("![a cat](https://example.com/cat.png)"), "<p>a cat</p>\n")
        let body = MarkdownHTML.body("![a cat](cat.png)") { $0 == "cat.png" ? "data:image/png;base64,AA" : nil }
        XCTAssertEqual(body, "<p><img src=\"data:image/png;base64,AA\" alt=\"a cat\"></p>\n")
    }
}
