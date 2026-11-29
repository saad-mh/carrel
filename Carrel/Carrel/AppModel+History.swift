// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel+History.swift
//  Carrel
//
//  Created by Saad on 29/11/26.
//

import AppKit
import CarrelServices

enum HistoryKeys {
    static let keep = "keepHistory"
    static let days = "historyDays"
    static let queries = "historyKeepQueries"
    static let listedOnly = "historyQueriesListedOnly"
    static let hosts = "historyQueryHosts"
}

/// what was opened in carrel. separate from the system's recents.
extension AppModel {
    var keepsLog: Bool { UserDefaults.standard.object(forKey: HistoryKeys.keep) as? Bool ?? true }

    func openHistory() {
        showWindow()
        change { $0.open(Tab(path: Tab.historyPath)) }
    }

    // MARK: - recording

    func record(file url: URL, bookmark: Data?) {
        guard keepsLog, url.path != playground.path else { return }
        editLog {
            $0.record(HistoryKind(file: url, note: isNote(url)), title: url.lastPathComponent,
                      location: url.path, bookmark: bookmark)
        }
    }

    func record(page url: URL, title: String?) {
        guard keepsLog, ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        let address = storedAddress(url)
        editLog { $0.record(.web, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? address, location: address) }
    }

    func retitle(page url: URL, title: String) {
        guard keepsLog else { return }
        let address = storedAddress(url)
        guard log.entries.first(where: { $0.location == address }).map({ $0.title != title }) == true else { return }
        editLog { $0.retitle(address, to: title) }
    }

    private func storedAddress(_ url: URL) -> String {
        let defaults = UserDefaults.standard
        let listed = defaults.bool(forKey: HistoryKeys.listedOnly)
        return HistoryAddress.stored(
            url, keepQuery: defaults.bool(forKey: HistoryKeys.queries),
            hosts: listed ? HistoryAddress.hosts(defaults.string(forKey: HistoryKeys.hosts) ?? "") : nil)
    }

    private func isNote(_ url: URL) -> Bool {
        guard let root = notesFolder else { return false }
        let notes = root.appending(path: "Notes").resolvingSymlinksInPath().path
        return ["md", "markdown", "mdown", "txt"].contains(url.pathExtension.lowercased())
            && url.resolvingSymlinksInPath().path.hasPrefix(notes + "/")
    }

    // MARK: - changing

    func editLog(_ edit: (inout History) -> Void) {
        var next = log
        edit(&next)
        next.prune(days: UserDefaults.standard.integer(forKey: HistoryKeys.days))
        guard next != log else { return }
        log = next
        logChanged = true
    }

    /// written with the session, and at once after something is removed.
    func saveLog() {
        guard logChanged else { return }
        do {
            try logStore.save(log)
            logChanged = false
        } catch {
            NSLog("carrel: history not saved: \(error.localizedDescription)")
        }
    }

    /// system recents are left alone.
    func clearLog() {
        editLog { $0 = History() }
        windows.forgetClosed()
        save()
        // a history once set aside as unreadable still holds addresses
        try? FileManager.default.removeItem(at: logStore.url.appendingPathExtension("unreadable"))
    }

    func confirmClearingLog() {
        let alert = NSAlert()
        alert.messageText = "Clear all history?"
        alert.informativeText = "Closed windows are forgotten too. Your files and bookmarks are not touched."
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { clearLog() }
    }

    // MARK: - opening again

    /// in a new tab beside the history tab's own, or in a split.
    func reopen(_ entry: HistoryEntry, from tab: UUID, split: Bool = false) {
        let pane = pane(containing: tab)
        if entry.kind == .web {
            guard let url = URL(string: entry.location) else { return NSSound.beep() }
            if split { openLink(url, from: tab) } else { openWeb(url, in: pane) }
            return
        }
        withAccess(to: entry) { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return NSSound.beep() }
            if split { open(url, beside: tab) } else { open([url], in: pane) }
        }
    }

    func fileExists(_ entry: HistoryEntry) -> Bool {
        var found = false
        // looking must not try to mount a drive that is away
        withAccess(to: entry, options: .withoutMounting) { found = FileManager.default.fileExists(atPath: $0.path) }
        return found
    }

    func reveal(_ entry: HistoryEntry) {
        withAccess(to: entry) { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    }

    /// the entry's own path, with whatever sandbox access its bookmark or a linked folder gives.
    private func withAccess(to entry: HistoryEntry, options: URL.BookmarkResolutionOptions = [],
                            _ work: (URL) -> Void) {
        var stale = false
        let url = URL(fileURLWithPath: entry.location)
        if let bookmark = entry.bookmark,
           let saved = try? URL(resolvingBookmarkData: bookmark, options: options.union([.withSecurityScope, .withoutUI]),
                                bookmarkDataIsStale: &stale),
           // a bookmark follows a moved file, but the entry is about this path
           saved.path == url.path, saved.startAccessingSecurityScopedResource() {
            defer { saved.stopAccessingSecurityScopedResource() }
            work(saved)
        } else {
            vault.access(url, work)
        }
    }
}
