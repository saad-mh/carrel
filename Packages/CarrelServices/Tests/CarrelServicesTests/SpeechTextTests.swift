// SPDX-License-Identifier: GPL-3.0-only
//
//  SpeechTextTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import XCTest

final class SpeechTextTests: XCTestCase {
    private func clean(_ source: String) -> String {
        SpeechText(source).text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func testMarkdown() {
        XCTAssertEqual(clean("## A *bold* **claim**\n> - [x] `done` ~~old~~"), "A bold claim done old")
        XCTAssertEqual(clean("see [the notes](notes.md) and ![a chart](c.png)"), "see the notes and a chart")
        XCTAssertEqual(clean("| a | b |\n|---|:-:|\n---\n```swift\nlet x\n```"), "a b let x")
        XCTAssertEqual(clean("snake_case and 2*3 stay"), "snake_case and 2*3 stay")
    }

    func testClutter() {
        XCTAssertEqual(clean("read https://example.com/a?b=1. then www.example.org"), "read . then")
        XCTAssertEqual(clean("one\n12\nPage 3 of 40\nTwo"), "one Two")
        XCTAssertEqual(clean("42"), "42")
        XCTAssertEqual(clean(#"$\alpha + \beta$ costs $5"#), "+ costs $5")
    }

    func testWrappedLines() {
        XCTAssertEqual(SpeechText("an exam-\nple of a\nwrapped line.\nNext").text, "an example of a wrapped line.\nNext")
    }

    func testSourceRanges() {
        let source = "# Hi 🎓 **there**, exam-\nple"
        let spoken = SpeechText(source)
        func original(_ word: String) -> String? {
            let range = (spoken.text as NSString).range(of: word)
            return spoken.source(range).map { (source as NSString).substring(with: $0) }
        }
        XCTAssertEqual(original("Hi"), "Hi")
        XCTAssertEqual(original("there"), "there")
        XCTAssertEqual(original("example"), "exam-\nple")
        XCTAssertNil(spoken.source(NSRange(location: 0, length: 999)))
    }
}
