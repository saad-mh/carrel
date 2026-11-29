// SPDX-License-Identifier: GPL-3.0-only
//
//  HistoryTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 29/11/26.
//

import XCTest
@testable import CarrelServices

final class HistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func add(_ history: inout History, _ location: String, _ kind: HistoryKind = .pdf,
                     after seconds: TimeInterval = 0) {
        history.record(kind, title: URL(fileURLWithPath: location).lastPathComponent, location: location,
                       at: start.addingTimeInterval(seconds))
    }

    func testReopeningSoonUpdatesTheEntry() {
        var history = History()
        add(&history, "/a.pdf")
        let first = history.entries[0].id
        add(&history, "/b.pdf", after: 10)
        add(&history, "/a.pdf", after: 299)
        XCTAssertEqual(history.entries.map(\.location), ["/a.pdf", "/b.pdf"])
        XCTAssertEqual(history.entries[0].id, first)
        XCTAssertEqual(history.entries[0].count, 2)

        add(&history, "/a.pdf", after: 299 + 300)
        XCTAssertEqual(history.entries.map(\.location), ["/a.pdf", "/a.pdf", "/b.pdf"])
        XCTAssertEqual(history.entries.map(\.count), [3, 2, 1])
    }

    func testRetention() {
        var history = History()
        add(&history, "/old.pdf")
        add(&history, "/new.pdf", after: 40 * 86_400)
        let now = start.addingTimeInterval(41 * 86_400)
        var forever = history, month = history, quarter = history
        forever.prune(days: 0, now: now)
        month.prune(days: 30, now: now)
        quarter.prune(days: 90, now: now)
        XCTAssertEqual(forever.entries.count, 2)
        XCTAssertEqual(month.entries.map(\.location), ["/new.pdf"])
        XCTAssertEqual(quarter.entries.count, 2)
    }

    func testFiltersSearchAndSort() {
        var history = History()
        add(&history, "/Biology/cells.pdf")
        add(&history, "/Biology/cells.pdf", after: 1_000)
        add(&history, "/Maths/sums.xlsx", .sheet, after: 2_000)
        add(&history, "https://example.com/mitosis", .web, after: 3_000)
        let names = { (entries: [HistoryEntry]) in entries.map(\.title) }
        XCTAssertEqual(names(history.matching([.sheet])), ["sums.xlsx"])
        XCTAssertEqual(names(history.matching([.sheet, .web])), ["mitosis", "sums.xlsx"])
        XCTAssertEqual(names(history.matching(query: "bio cells")), ["cells.pdf", "cells.pdf"])
        XCTAssertEqual(names(history.matching(query: "example.com")), ["mitosis"])
        XCTAssertEqual(history.matching([.web], query: "sums"), [])
        XCTAssertEqual(names(history.matching(sort: .most)), ["cells.pdf", "mitosis", "sums.xlsx"])
        XCTAssertEqual(history.matching(sort: .most)[0].count, 2)
    }

    func testDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var history = History()
        add(&history, "/a.pdf")
        add(&history, "/b.pdf", after: 86_400)
        add(&history, "/c.pdf", after: 86_401)
        XCTAssertEqual(History.days(history.entries, calendar: calendar).map(\.entries.count), [2, 1])
    }

    func testQueryStripping() {
        let url = URL(string: "https://me:secret@docs.example.com/page?token=abc#part")!
        XCTAssertEqual(HistoryAddress.stored(url), "https://docs.example.com/page#part")
        XCTAssertEqual(HistoryAddress.stored(url, keepQuery: true),
                       "https://docs.example.com/page?token=abc#part")
        XCTAssertEqual(HistoryAddress.stored(url, keepQuery: true, hosts: ["Example.com"]),
                       "https://docs.example.com/page?token=abc#part")
        XCTAssertEqual(HistoryAddress.stored(url, keepQuery: true, hosts: ["ample.com"]),
                       "https://docs.example.com/page#part")
        XCTAssertEqual(HistoryAddress.stored(URL(string: "https://a.com/cb#access_token=abc")!),
                       "https://a.com/cb")
        XCTAssertEqual(HistoryAddress.hosts("a.com, https://b.org/x?y=1\nc.net"), ["a.com", "b.org", "c.net"])
    }

    func testKinds() {
        let kind = { HistoryKind(file: URL(fileURLWithPath: "/x/" + $0)) }
        XCTAssertEqual(["a.PDF", "a.docx", "a.csv", "a.pptx", "a.md", "a.png", "a"].map(kind),
                       [.pdf, .word, .sheet, .slides, .text, .image, .text])
        XCTAssertEqual(HistoryKind(file: URL(fileURLWithPath: "/n/Notes/a.md"), note: true), .note)
    }

    func testStoreKeepsEntriesAndSetsAsideDamage() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(url: folder.appending(path: "history.json"))
        XCTAssertEqual(store.load(), History())
        var history = History()
        add(&history, "/a.pdf")
        try store.save(history)
        XCTAssertEqual(store.load(), history)
        try Data("nope".utf8).write(to: store.url)
        XCTAssertEqual(store.load(), History())
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url.path + ".unreadable"))
    }
}
