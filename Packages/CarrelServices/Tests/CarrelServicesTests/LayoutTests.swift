// SPDX-License-Identifier: GPL-3.0-only
//
//  LayoutTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class LayoutTests: XCTestCase {
    private func layout(_ names: String...) -> Layout {
        var layout = Layout()
        for name in names { layout.open(Tab(path: name)) }
        return layout
    }

    private func paths(_ layout: Layout) -> [[String]] { layout.panes.map { $0.tabs.map(\.path) } }

    func testKeyboardMovesBetweenTabsAndPanes() {
        var layout = self.layout("/a", "/b")
        layout.cycleTab(by: 1)
        XCTAssertEqual(layout.focusedPane.activeTab?.path, "/a")
        layout.cycleTab(by: -1)
        XCTAssertEqual(layout.focusedPane.activeTab?.path, "/b")

        let first = layout.focused
        layout.split(first, edge: .right)
        layout.focusNextPane()
        XCTAssertEqual(layout.focused, first)
        layout.moveTabToNextPane()
        XCTAssertNotEqual(layout.focused, first)
        XCTAssertEqual(layout.focusedPane.tabs.map(\.path), ["/b"])
    }

    func testOpenSameFileTwiceKeepsOneTab() {
        XCTAssertEqual(paths(layout("a", "b", "a")), [["a", "b"]])
        XCTAssertEqual(layout("a", "b", "a").focusedPane.activeTab?.path, "a")
    }

    func testSplitStopsAtLimitAndFlattensSameAxis() {
        var l = layout("a")
        for _ in 0..<3 { XCTAssertNotNil(l.split(l.focused, edge: .right)) }
        XCTAssertNil(l.split(l.focused, edge: .right))
        guard case .split(let split) = l.root else { return XCTFail() }
        XCTAssertEqual(split.children.count, 4)
        XCTAssertEqual(split.ratios.reduce(0, +), 1, accuracy: 0.0001)
    }

    func testClosingLastTabCollapsesSplit() {
        var l = layout("a")
        l.split(l.focused, edge: .bottom, with: Tab(path: "b"))
        l.close(l.focusedPane.active!)
        guard case .pane = l.root else { return XCTFail() }
        XCTAssertEqual(l.focusedPane.activeTab?.path, "a")
        l.close(l.focusedPane.active!)
        XCTAssertEqual(l.panes.count, 1)
    }

    func testMove() {
        var l = layout("a", "b")
        let first = l.focused
        let b = l.focusedPane.active!
        l.move(b, to: first, edge: .left)
        XCTAssertEqual(paths(l), [["b"], ["a"]])
        l.move(b, to: first)
        XCTAssertEqual(paths(l), [["a", "b"]])
    }

    func testMoveAtLimitLosesNothing() {
        var l = layout("a", "b")
        let first = l.focused
        let b = l.focusedPane.active!
        for _ in 0..<3 { l.split(first, edge: .right) }
        let before = l
        l.move(b, to: first, edge: .top)
        XCTAssertEqual(l, before)
    }

    func testMoveOnlyTabOntoOwnEdgeDoesNothing() {
        var l = layout("a")
        let before = l
        l.move(l.focusedPane.active!, to: l.focused, edge: .left)
        XCTAssertEqual(l, before)
    }

    func testPresetsKeepEveryTab() {
        var l = layout("a")
        l.apply(.grid)
        for (pane, name) in zip(l.panes.dropFirst(), ["b", "c", "d"]) { l.open(Tab(path: name), in: pane.id) }
        for preset in Preset.allCases {
            var copy = l
            copy.apply(preset)
            XCTAssertEqual(copy.panes.count, preset.paneCount)
            XCTAssertEqual(paths(copy).flatMap { $0 }.sorted(), ["a", "b", "c", "d"])
            XCTAssertNotNil(copy.pane(copy.focused))
        }
    }

    func testSessionRoundTripAndBadFileIsSetAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SessionStore(url: dir.appendingPathComponent("session.json"))
        XCTAssertNil(store.load())

        var l = layout("a")
        l.split(l.focused, edge: .right, with: Tab(path: "b", view: ViewState(page: 3, zoom: 1.5)))
        let windows = Windows(l)
        try store.save(windows)
        XCTAssertEqual(store.load(), windows)

        // a session from before there were several windows
        let layoutJSON = String(decoding: try JSONEncoder().encode(l), as: UTF8.self)
        try Data("{\"version\":1,\"layout\":\(layoutJSON)}".utf8).write(to: store.url)
        XCTAssertEqual(store.load()?.open.map(\.layout), [l])

        try Data("not json".utf8).write(to: store.url)
        XCTAssertNil(store.load())
        let aside = store.url.appendingPathExtension("unreadable")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not json")
    }

    func testRepairFixesBadRatiosAndFocus() {
        var l = layout("a")
        l.root = .split(Split(axis: .row, children: [.pane(Pane()), .pane(Pane())], ratios: [-1]))
        l.repair()
        guard case .split(let split) = l.root else { return XCTFail() }
        XCTAssertEqual(split.ratios, [0.5, 0.5])
        XCTAssertNotNil(l.pane(l.focused))
    }

    func testTextFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("héllo".utf8).write(to: url)
        XCTAssertEqual(try TextFile.read(url), "héllo")
        try Data([1, 0, 2]).write(to: url)
        XCTAssertThrowsError(try TextFile.read(url)) { XCTAssertEqual($0 as? TextFile.Failure, .notText) }
        try Data(repeating: 65, count: TextFile.limit + 1).write(to: url)
        XCTAssertThrowsError(try TextFile.read(url)) { XCTAssertEqual($0 as? TextFile.Failure, .tooLarge) }
    }
}
