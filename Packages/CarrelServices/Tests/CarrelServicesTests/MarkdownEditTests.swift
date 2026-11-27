// SPDX-License-Identifier: GPL-3.0-only
//
//  MarkdownEditTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class MarkdownEditTests: XCTestCase {
    private func apply(_ edit: MarkdownEdit, to string: String) -> String {
        (string as NSString).replacingCharacters(in: edit.range, with: edit.text)
    }

    func testWrapToggles() {
        let range = NSRange(location: 2, length: 1)
        let bold = MarkdownEdit.wrap("a b c", range, "**")
        XCTAssertEqual(apply(bold, to: "a b c"), "a **b** c")
        let back = MarkdownEdit.wrap("a **b** c", bold.selection, "**")
        XCTAssertEqual(apply(back, to: "a **b** c"), "a b c")
        XCTAssertEqual(back.selection, range)
        // italic inside bold adds a star instead of eating one
        let italic = MarkdownEdit.wrap("a **b** c", bold.selection, "*")
        XCTAssertEqual(apply(italic, to: "a **b** c"), "a ***b*** c")
    }

    func testPrefixLines() {
        let text = "one\ntwo\nthree"
        let numbered = apply(MarkdownEdit.prefix(text, NSRange(location: 0, length: 5), .number), to: text)
        XCTAssertEqual(numbered, "1. one\n2. two\nthree")
        let all = NSRange(location: 0, length: 12)
        let tasks = apply(MarkdownEdit.prefix(numbered, all, .task), to: numbered)
        XCTAssertEqual(tasks, "- [ ] one\n- [ ] two\nthree")
        let off = apply(MarkdownEdit.prefix(tasks, all, .task), to: tasks)
        XCTAssertEqual(off, "one\ntwo\nthree")
        XCTAssertEqual(MarkdownEdit.prefix("", NSRange(), .heading).selection, NSRange(location: 2, length: 0))
    }

    func testLinkPutsTheCursorWhereSomethingIsMissing() {
        XCTAssertEqual(MarkdownEdit.link("", NSRange()).selection.location, 1)
        let named = MarkdownEdit.link("site", NSRange(location: 0, length: 4))
        XCTAssertEqual(named.text, "[site]()")
        XCTAssertEqual(named.selection.location, 7)
        let full = MarkdownEdit.link("site", NSRange(location: 0, length: 4), url: "https://a.b")
        XCTAssertEqual(full.selection.location, (full.text as NSString).length)
    }
}
