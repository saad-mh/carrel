// SPDX-License-Identifier: GPL-3.0-only
//
//  VaultTests.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class VaultTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ path: String, _ text: String = "") throws {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testScanListsVisibleFilesRelativeToTheFolder() throws {
        for path in ["b.pdf", "a/week 10.md", "a/week 2.md", ".hidden", ".git/config", "App.app/Contents/x"] {
            try write(path)
        }
        XCTAssertEqual(VaultScan.files(in: folder), ["a/week 2.md", "a/week 10.md", "b.pdf"])
        XCTAssertNil(VaultScan.files(in: folder.appending(path: "gone")))
    }

    func testTreePutsFoldersFirst() {
        let tree = FileNode.tree(["a.txt", "z/deep/c.md", "z/b.md"])
        XCTAssertEqual(tree.map(\.name), ["z", "a.txt"])
        XCTAssertEqual(tree[0].children?.map(\.path), ["z/deep", "z/b.md"])
        XCTAssertEqual(tree[0].children?[0].children?.map(\.path), ["z/deep/c.md"])
        XCTAssertNil(tree[1].children)
    }

    func testIndexKeepsEachFolderAndSurvivesDamage() throws {
        let url = folder.appending(path: "index.sqlite3")
        var index: VaultIndex? = VaultIndex(url: url)
        index?.replace("/one", with: ["b", "a's"])
        index?.replace("/two", with: ["c"])
        index = VaultIndex(url: url)
        XCTAssertEqual(index?.files(in: "/one"), ["b", "a's"])
        index?.replace("/one", with: [])
        XCTAssertEqual(index?.files(in: "/one"), [])
        XCTAssertEqual(index?.files(in: "/two"), ["c"])
        index = nil
        try Data(repeating: 7, count: 4096).write(to: url)
        index = VaultIndex(url: url)
        index?.replace("/one", with: ["x"])
        XCTAssertEqual(index?.files(in: "/one"), ["x"])
    }

    private func items(_ labels: [String]) -> [Fuzzy.Item] {
        labels.map { Fuzzy.Item(url: URL(fileURLWithPath: "/" + $0), label: $0) }
    }

    func testSearchPrefersTheName() {
        let all = items(["cell/other.pdf", "bio/the cell.pdf", "bio/Cell notes.md", "chemistry lab.pdf"])
        XCTAssertEqual(Fuzzy.search("cell", in: all).map(\.label),
                       ["bio/Cell notes.md", "bio/the cell.pdf", "cell/other.pdf"])
        XCTAssertEqual(Fuzzy.search("chlab", in: all).map(\.label), ["chemistry lab.pdf"])
        XCTAssertEqual(Fuzzy.search("bio notes", in: all).map(\.label), ["bio/Cell notes.md"])
        XCTAssertEqual(Fuzzy.search("  ", in: all), [])
        XCTAssertEqual(Fuzzy.search("Réport", in: items(["report.txt"])).count, 1)
    }

    func testSearchingThousandsOfFilesIsQuick() {
        let all = items((0..<10_000).map { "course \($0 % 20)/lecture notes \($0).pdf" })
        let start = Date()
        XCTAssertEqual(Fuzzy.search("lect 9999", in: all).first?.label, "course 19/lecture notes 9999.pdf")
        // a debug build; a release one is many times faster
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }

    func testPinsRoundTripAndSetAsideDamage() throws {
        let store = PinStore(url: folder.appending(path: "pins.json"))
        XCTAssertEqual(store.load(), [])
        try store.save([Pin(path: "/a", bookmark: Data([1]))])
        XCTAssertEqual(store.load(), [Pin(path: "/a", bookmark: Data([1]))])
        try Data("nope".utf8).write(to: store.url)
        XCTAssertEqual(store.load(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url.path + ".unreadable"))
    }
}

extension Fuzzy.Item: Equatable {
    public static func == (a: Self, b: Self) -> Bool { a.url == b.url }
}
