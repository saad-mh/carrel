// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import Observation

@Observable
final class AppModel {
    private(set) var layout: Layout
    private(set) var recents = NSDocumentController.shared.recentDocumentURLs

    /// pdfs with unsaved annotations, by path.
    var unsaved: [String: PDFFile] = [:]
    /// bumped to rebuild viewers after their file is replaced.
    private(set) var reloads: [String: Int] = [:]

    @ObservationIgnored let pdfs = NSMapTable<NSString, PDFFile>.strongToWeakObjects()
    @ObservationIgnored let pdfStore: PDFStore
    let vault: VaultModel
    let speaker = Speaker()
    /// the ⌘K sheet is up.
    var switching = false

    var bookmarks: [Bookmark]
    let downloads = Downloads()
    /// back and forward history of web tabs that are not on screen.
    @ObservationIgnored var history: [UUID: Any] = [:]
    @ObservationIgnored let bookmarkStore: BookmarkStore
    var log: History
    @ObservationIgnored let logStore: HistoryStore
    @ObservationIgnored var logChanged = false
    /// web tabs just opened, whose first page goes into the history. restored ones don't.
    @ObservationIgnored var unvisited: Set<UUID> = []

    /// notes being edited, by path.
    var notes: [String: NoteFile] = [:]
    var notesRoot = AppModel.restoreNotesFolder()
    /// the note in the floating panel, and its viewer while the panel has the keyboard.
    @ObservationIgnored var quickNote: NoteFile?
    @ObservationIgnored var quickViewer: () -> DocumentViewer? = { nil }
    @ObservationIgnored let directory: URL

    /// viewers on screen, by tab. only they hold a loaded document.
    @ObservationIgnored var live: [UUID: DocumentViewer] = [:]
    @ObservationIgnored private var urls: [UUID: URL] = [:]
    @ObservationIgnored private var saved: Layout?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private let store: SessionStore

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Carrel")) {
        let store = SessionStore(url: directory.appending(path: "session.json"))
        self.store = store
        self.directory = directory
        pdfStore = PDFStore(directory: directory)
        vault = VaultModel(directory: directory)
        bookmarkStore = BookmarkStore(url: directory.appending(path: "bookmarks.json"))
        bookmarks = bookmarkStore.load()
        logStore = HistoryStore(url: directory.appending(path: "history.json"))
        log = logStore.load()
        let restored = store.load()
        layout = restored ?? Layout()
        saved = restored
        downloads.open = { [weak self] in self?.open([$0]) }
        editLog { _ in } // drops what has outlived the retention setting
        // a crash or forced quit loses a few seconds of scrolling at most
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    // MARK: - window

    /// on unless turned off in settings.
    var keepsRunning: Bool { UserDefaults.standard.object(forKey: SettingsView.keepRunningKey) as? Bool ?? true }

    func showWindow() { window?.makeKeyAndOrderFront(nil) }

    // MARK: - changing the workspace

    /// every change goes through here, so viewers record their place before views move.
    func change(_ edit: (inout Layout) -> Void) {
        capture()
        edit(&layout)
        let open = Set(layout.panes.flatMap(\.tabs).map(\.id))
        for (id, url) in urls where !open.contains(id) {
            url.stopAccessingSecurityScopedResource()
            urls[id] = nil
        }
        history = history.filter { open.contains($0.key) }
        if let tab = speaker.tab, !open.contains(tab) { speaker.stop() }
        releaseNotes(keeping: layout.panes.flatMap(\.tabs).map(\.path))
        save()
    }

    /// divider drags: no viewer moves, so nothing to capture.
    func setRatios(_ ratios: [Double], for split: UUID) {
        var next = layout
        next.setRatios(ratios, for: split)
        if next != layout { layout = next }
    }

    /// a change within a tab: nothing opens, closes or moves.
    func update(_ next: Layout) {
        if next != layout { layout = next }
    }

    func focus(_ pane: UUID) {
        if layout.focused != pane { layout.focused = pane }
    }

    func open(_ files: [URL], in pane: UUID? = nil, recent: Bool = true) {
        showWindow()
        for url in files where !url.hasDirectoryPath {
            let tab = makeTab(url)
            change { $0.open(tab, in: pane) }
            record(file: url, bookmark: tab.bookmark)
            // new notes are renamed within seconds, which would strand the entry
            if recent { noteRecent(url) }
        }
    }

    /// a file dropped on a pane's edge opens in a new pane there.
    func open(_ url: URL, splitting pane: UUID, edge: CarrelServices.Edge) {
        guard layout.canSplit, !url.hasDirectoryPath else { return open([url], in: pane) }
        let tab = makeTab(url)
        change { $0.split(pane, edge: edge, with: tab) }
        record(file: url, bookmark: tab.bookmark)
        noteRecent(url)
    }

    /// in another pane than the tab it came from, or a new one.
    func open(_ url: URL, beside source: UUID) {
        let tab = makeTab(url)
        change { $0.open(tab, beside: source) }
        record(file: url, bookmark: tab.bookmark)
        noteRecent(url)
    }

    /// a file picked in the sidebar or the switcher.
    func openFromVault(_ url: URL) {
        vault.access(url) { open([$0]) }
    }

    var playground: URL { directory.appending(path: "Playground.md") }

    /// the practice page, copied out of the app so it can be edited.
    func openPlayground() {
        let url = playground
        do {
            if !FileManager.default.fileExists(atPath: url.path),
               let original = Bundle.main.url(forResource: "Playground", withExtension: "md") {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: original, to: url)
            }
            open([url], recent: false)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { open(panel.urls) }
    }

    /// asks first when this is the last tab on a file with unsaved changes.
    func close(_ id: UUID) {
        // naming and saving the note first means the tab closes on its final path
        if let tab = layout.tab(id) { openNote(at: tab.path)?.rename() }
        guard let tab = layout.tab(id) else { return }
        if let file = unsavedFile(at: tab.path) {
            if let other = layout.panes.flatMap(\.tabs).first(where: { $0.id != id && $0.path == tab.path }) {
                _ = url(for: other) // the file stays open there, so keep access to it
            } else if !confirmDiscarding([file]) {
                return
            }
        }
        change { $0.close(id) }
    }

    func closeFocused() {
        // in another window, such as settings, close that instead of a tab behind it
        if let key = NSApp.keyWindow, let window, key !== window, key.styleMask.contains(.closable) {
            return key.performClose(nil)
        }
        // never close tabs nobody can see
        if window?.isVisible == false { return }
        let pane = layout.focusedPane
        if let tab = pane.active {
            close(tab)
        } else if layout.panes.count > 1 {
            change { $0.removePane(pane.id) }
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    var focusedViewer: DocumentViewer? { quickViewer() ?? layout.focusedPane.active.flatMap { live[$0] } }

    func readAloud() {
        guard let viewer = focusedViewer else { return NSSound.beep() }
        let tab = live.first { $0.value === viewer }?.key
        viewer.reading { [speaker] reading in
            if let reading, speaker.read(reading, tab: tab) { return }
            NSSound.beep()
        }
    }

    // MARK: - files

    private func makeTab(_ url: URL) -> Tab {
        let scoped = url.startAccessingSecurityScopedResource()
        let bookmark = try? url.bookmarkData(options: .withSecurityScope)
        let tab = Tab(path: url.path, bookmark: bookmark)
        if scoped { urls[tab.id] = url }
        return tab
    }

    /// the tab's file, with sandbox access for as long as the tab stays open.
    func url(for tab: Tab) -> URL {
        if let url = urls[tab.id] { return url }
        var stale = false
        if let bookmark = tab.bookmark,
           let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                              bookmarkDataIsStale: &stale),
           url.startAccessingSecurityScopedResource() {
            urls[tab.id] = url
            // the file moved: everything else matches tabs by path
            if url.path != tab.path { layout.relocate(tab.id, to: url.path) }
            return url
        }
        return URL(fileURLWithPath: tab.path)
    }

    /// a replaced file is a new file on disk, so its bookmarks are made afresh.
    func refreshBookmarks(_ url: URL) {
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope) else { return }
        change { $0.setBookmark(bookmark, forPath: url.path) }
        editLog { $0.setBookmark(bookmark, for: url.path) }
    }

    /// follows a renamed file in every tab showing it.
    func relocate(_ path: String, to url: URL) {
        let tabs = layout.panes.flatMap(\.tabs).filter { $0.path == path }
        for tab in tabs {
            urls.removeValue(forKey: tab.id)?.stopAccessingSecurityScopedResource()
            layout.relocate(tab.id, to: url.path)
        }
        editLog { $0.relocate(path, to: url.path, title: url.lastPathComponent) }
        refreshBookmarks(url)
        vault.relocate(path, to: url)
    }

    func reload(_ url: URL) {
        change { _ in }
        reloads[url.path, default: 0] += 1
    }

    private func noteRecent(_ url: URL) {
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        // the system list updates on the next turn of the run loop
        DispatchQueue.main.async { self.recents = NSDocumentController.shared.recentDocumentURLs }
    }

    func clearRecents() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        recents = []
    }

    // MARK: - session

    private func capture() {
        var next = layout
        for (id, viewer) in live { next.setView(viewer.capture(), for: id) }
        if next != layout { layout = next }
    }

    func save() {
        saveLog()
        capture()
        guard layout != saved else { return }
        do {
            try store.save(layout)
            saved = layout
        } catch {
            NSLog("carrel: session not saved: \(error.localizedDescription)")
        }
    }
}
