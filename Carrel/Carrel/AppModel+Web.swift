// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel+Web.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices

/// web tabs and bookmarks.
extension AppModel {
    func openWeb(_ url: URL, in pane: UUID? = nil) {
        openPage(url) { $0.open($1, in: pane) }
    }

    func openLink(_ url: URL, from tab: UUID) {
        openPage(url) { $0.open($1, beside: tab) }
    }

    private func openPage(_ url: URL, _ place: (inout Layout, Tab) -> Void) {
        let new = Tab(path: url.absoluteString)
        unvisited.insert(new.id)
        change { place(&$0, new) }
        // a tab already showing the page comes forward without loading, so count it here
        if layout.tab(new.id) == nil {
            unvisited.remove(new.id)
            record(page: url, title: layout.focusedPane.activeTab?.view.title)
        }
    }

    func newWebTab() {
        showWindow()
        openWeb(URL(string: "about:blank")!)
    }

    /// the page in a tab changed. no viewer moves, so there is nothing to capture; the timer saves.
    func webMoved(_ tab: UUID, to url: URL?, view: ViewState) {
        var next = layout
        if let url, ["http", "https"].contains(url.scheme) { next.relocate(tab, to: url.absoluteString) }
        next.setView(view, for: tab)
        update(next)
    }

    // MARK: - bookmarks

    func isBookmarked(_ url: URL) -> Bool { bookmarks.contains { $0.url == url.absoluteString } }

    func toggleBookmark(_ url: URL, title: String) {
        if isBookmarked(url) {
            bookmarks.removeAll { $0.url == url.absoluteString }
        } else {
            bookmarks.append(Bookmark(url: url.absoluteString, title: title.isEmpty ? url.absoluteString : title))
        }
        do {
            try bookmarkStore.save(bookmarks)
        } catch {
            NSLog("carrel: bookmarks not saved: \(error.localizedDescription)")
        }
    }
}
