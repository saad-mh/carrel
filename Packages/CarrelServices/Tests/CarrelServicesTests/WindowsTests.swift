// SPDX-License-Identifier: GPL-3.0-only
//
//  WindowsTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 29/11/26.
//

import XCTest
@testable import CarrelServices

final class WindowsTests: XCTestCase {
    private func paths(_ windows: Windows) -> [[String]] {
        windows.open.map { $0.layout.panes.flatMap(\.tabs).map(\.path) }
    }

    private func two() -> Windows {
        var windows = Windows()
        windows.currentLayout.open(Tab(path: "/a"))
        windows.add()
        windows.currentLayout.open(Tab(path: "/b"))
        return windows
    }

    func testOwnerAndMoveAcrossWindows() {
        var windows = two()
        let first = windows.open[0], second = windows.open[1]
        let tab = first.layout.panes[0].tabs[0].id
        XCTAssertEqual(windows.window(owning: tab), first.id)
        XCTAssertEqual(windows.window(owning: second.layout.focused), second.id)
        XCTAssertNil(windows.window(owning: UUID()))

        windows.move(tab, to: second.layout.focused, edge: .right)
        XCTAssertEqual(paths(windows), [[], ["/b", "/a"]])
        XCTAssertEqual(windows.current, second.id)
        XCTAssertEqual(windows.window(owning: windows[second.id]!.root.splitIDs[0]), second.id)
    }

    func testMoveIntoAFullWindowKeepsTheTab() {
        var windows = two()
        let second = windows.open[1].id
        while windows[second]!.canSplit { windows[second]!.split(windows[second]!.focused, edge: .right) }
        windows.move(windows.open[0].layout.panes[0].tabs[0].id, to: windows[second]!.focused, edge: .left)
        XCTAssertEqual(paths(windows), [["/a"], ["/b"]])
    }

    func testCloseAndReopen() {
        var windows = two()
        let second = windows.open[1]
        windows.close(second.id)
        XCTAssertEqual(paths(windows), [["/a"]])
        XCTAssertEqual(windows.current, windows.open[0].id)
        XCTAssertEqual(windows.closed.map(\.id), [second.id])
        // the last window stays
        windows.close(windows.current)
        XCTAssertEqual(windows.open.count, 1)

        XCTAssertEqual(windows.reopen(second.id), second.id)
        XCTAssertEqual(windows[second.id], second.layout)
        XCTAssertTrue(windows.closed.isEmpty)
    }

    func testEmptyAndUnwantedWindowsAreNotKept() {
        var windows = two()
        windows.close(windows.add())
        windows.close(windows.open[1].id, keep: false)
        XCTAssertTrue(windows.closed.isEmpty)
    }

    func testClosedAreCappedAndExpire() {
        var windows = Windows()
        let now = Date()
        for number in 0..<15 {
            let id = windows.add()
            windows.currentLayout.open(Tab(path: "/\(number)"))
            windows.close(id, now: now)
        }
        XCTAssertEqual(windows.closed.count, Windows.keptClosed)
        windows.prune(historyDays: 90, now: now.addingTimeInterval(29 * 86_400))
        XCTAssertEqual(windows.closed.count, Windows.keptClosed)
        windows.prune(now: now.addingTimeInterval(31 * 86_400))
        XCTAssertTrue(windows.closed.isEmpty)

        let id = windows.add()
        windows.currentLayout.open(Tab(path: "/short"))
        windows.close(id, now: now)
        windows.prune(historyDays: 7, now: now.addingTimeInterval(8 * 86_400))
        XCTAssertTrue(windows.closed.isEmpty)
    }
}
