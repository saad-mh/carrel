// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CarrelServices
import Observation

@Observable
final class AppModel {
    private(set) var layout: Layout
    private(set) var recents = NSDocumentController.shared.recentDocumentURLs

    /// viewers on screen, by tab. only they hold a loaded document.
    @ObservationIgnored var live: [UUID: DocumentViewer] = [:]
    @ObservationIgnored private var urls: [UUID: URL] = [:]
    @ObservationIgnored private var saved: Layout?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let store: SessionStore

    init(store: SessionStore = SessionStore(
        url: URL.applicationSupportDirectory.appending(path: "Carrel/session.json"))) {
        self.store = store
        let restored = store.load()
        layout = restored ?? Layout()
        saved = restored
        // a crash or forced quit loses a few seconds of scrolling at most
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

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
        save()
    }

    /// divider drags: no viewer moves, so nothing to capture.
    func setRatios(_ ratios: [Double], for split: UUID) {
        var next = layout
        next.setRatios(ratios, for: split)
        if next != layout { layout = next }
    }

    func focus(_ pane: UUID) {
        if layout.focused != pane { layout.focused = pane }
    }

    func open(_ files: [URL], in pane: UUID? = nil) {
        for url in files where !url.hasDirectoryPath {
            let tab = makeTab(url)
            change { $0.open(tab, in: pane) }
            noteRecent(url)
        }
    }

    /// a file dropped on a pane's edge opens in a new pane there.
    func open(_ url: URL, splitting pane: UUID, edge: CarrelServices.Edge) {
        guard layout.canSplit, !url.hasDirectoryPath else { return open([url], in: pane) }
        let tab = makeTab(url)
        change { $0.split(pane, edge: edge, with: tab) }
        noteRecent(url)
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { open(panel.urls) }
    }

    func closeFocused() {
        let pane = layout.focusedPane
        if let tab = pane.active {
            change { $0.close(tab) }
        } else if layout.panes.count > 1 {
            change { $0.removePane(pane.id) }
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    var focusedViewer: DocumentViewer? { layout.focusedPane.active.flatMap { live[$0] } }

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
            return url
        }
        return URL(fileURLWithPath: tab.path)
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
