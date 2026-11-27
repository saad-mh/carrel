// SPDX-License-Identifier: GPL-3.0-only
//
//  WebTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class WebTests: XCTestCase {
    func testTypedTextIsAnAddressOrASearch() {
        let url = { WebAddress.url(from: $0)?.absoluteString }
        XCTAssertEqual(url(" example.com/a?b=1 "), "https://example.com/a?b=1")
        XCTAssertEqual(url("http://example.com"), "http://example.com")
        XCTAssertEqual(url("localhost:8000"), "https://localhost:8000")
        XCTAssertEqual(url("cell biology"), "https://duckduckgo.com/?q=cell%20biology")
        XCTAssertEqual(url("mitosis"), "https://duckduckgo.com/?q=mitosis")
        // never a way to reach files or run script
        XCTAssertEqual(WebAddress.url(from: "file:///etc/hosts")?.host(), "duckduckgo.com")
        XCTAssertEqual(WebAddress.url(from: "javascript:alert(1)")?.host(), "duckduckgo.com")
        XCTAssertNil(url("   "))
    }

    func testOnlyWebPathsAreWebTabs() {
        XCTAssertNotNil(Tab(path: "https://example.com").web)
        XCTAssertNotNil(Tab(path: "about:blank").web)
        XCTAssertNil(Tab(path: "/Users/me/https:/a.pdf").web)
    }

    func testLinkOpensBesideItsSource() {
        var layout = Layout()
        let source = Tab(path: "/a.pdf")
        layout.open(source)
        layout.open(Tab(path: "https://one.test"), beside: source.id)
        XCTAssertEqual(layout.panes.map { $0.tabs.map(\.path) }, [["/a.pdf"], ["https://one.test"]])
        // the second link joins the web pane instead of splitting again
        layout.open(Tab(path: "https://two.test"), beside: source.id)
        XCTAssertEqual(layout.panes.map { $0.tabs.count }, [1, 2])
        XCTAssertEqual(layout.focusedPane.activeTab?.path, "https://two.test")
    }

    func testLinkPrefersTheWebPaneWhenFull() {
        var layout = Layout()
        let source = Tab(path: "/a.pdf")
        layout.open(source)
        layout.apply(.grid)
        layout.open(Tab(path: "https://one.test"), in: layout.panes[2].id)
        layout.open(Tab(path: "https://two.test"), beside: source.id)
        XCTAssertEqual(layout.panes.map { $0.tabs.count }, [1, 0, 2, 0])
    }

    func testBookmarksRoundTripAndKeepAnUnreadableFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BookmarkStore(url: folder.appending(path: "bookmarks.json"))
        XCTAssertEqual(store.load(), [])
        try store.save([Bookmark(url: "https://one.test", title: "one")])
        XCTAssertEqual(store.load(), [Bookmark(url: "https://one.test", title: "one")])
        try Data("nonsense".utf8).write(to: store.url)
        XCTAssertEqual(store.load(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url.path + ".unreadable"))
    }

    func testContentRulesAreJSON() throws {
        let rules = try JSONSerialization.jsonObject(with: Data(ContentRules.json.utf8)) as? [Any]
        XCTAssertEqual(rules?.count, ContentRules.hosts.count)
    }
}
