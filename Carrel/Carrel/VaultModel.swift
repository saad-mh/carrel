// SPDX-License-Identifier: GPL-3.0-only
//
//  VaultModel.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import Observation

/// the linked folders, what is in them, and the pins.
@Observable
final class VaultModel {
    struct Folder: Identifiable {
        let path: String
        let bookmark: Data
        /// nil while the folder can't be reached, such as an unplugged drive.
        let url: URL?
        var tree: [FileNode] = []
        var count = 0
        var items: [Fuzzy.Item] = []
        var id: String { path }
        var name: String { URL(fileURLWithPath: path).lastPathComponent }
    }

    private struct Saved: Codable {
        var path: String
        var bookmark: Data
    }

    private static let key = "vaultFolders"

    private(set) var folders: [Folder] = []
    private(set) var pins: [Pin]

    @ObservationIgnored private let index: VaultIndex
    @ObservationIgnored private let pinStore: PinStore
    @ObservationIgnored private var scan: Task<Void, Never>?

    init(directory: URL) {
        index = VaultIndex(url: directory.appending(path: "vault-index.sqlite3"))
        pinStore = PinStore(url: directory.appending(path: "pins.json"))
        pins = pinStore.load()
        let saved = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? []
        folders = saved.map { Self.restore($0) }
        // the last scan shows at once; the new one follows
        for folder in folders { show(index.files(in: folder.path), in: folder.path) }
        rescan()
    }

    /// holds sandbox access for as long as the folder stays linked.
    private static func restore(_ saved: Saved) -> Folder {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: saved.bookmark, options: .withSecurityScope,
                                 bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource()
        else { return Folder(path: saved.path, bookmark: saved.bookmark, url: nil) }
        let fresh = stale ? try? url.bookmarkData(options: .withSecurityScope) : nil
        return Folder(path: url.path, bookmark: fresh ?? saved.bookmark, url: url)
    }

    // MARK: - folders

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose folders to show in the sidebar and search with ⌘K."
        panel.prompt = "Add Folder"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !folders.contains(where: { $0.path == url.path }) {
            do {
                let bookmark = try url.bookmarkData(options: .withSecurityScope)
                _ = url.startAccessingSecurityScopedResource()
                folders.append(Folder(path: url.path, bookmark: bookmark, url: url))
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        saveFolders()
        rescan()
    }

    /// unlinks the folder; nothing on disk changes.
    func remove(_ path: String) {
        guard let at = folders.firstIndex(where: { $0.path == path }) else { return }
        folders.remove(at: at).url?.stopAccessingSecurityScopedResource()
        index.replace(path, with: [])
        saveFolders()
    }

    private func saveFolders() {
        let saved = folders.map { Saved(path: $0.path, bookmark: $0.bookmark) }
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key)
    }

    // MARK: - scanning

    // shortcut: rescans on activation and after carrel's own changes; watch with FSEvents if that lags.
    func rescan() {
        scan?.cancel()
        let roots = folders.compactMap { folder in folder.url.map { (folder.path, $0) } }
        scan = Task { [weak self] in
            for (path, url) in roots {
                let work = Task.detached { VaultScan.files(in: url) }
                let files = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                guard let self, let files, files != self.index.files(in: path) else { continue }
                self.index.replace(path, with: files)
                self.show(files, in: path)
            }
        }
    }

    private func show(_ files: [String], in path: String) {
        guard let at = folders.firstIndex(where: { $0.path == path }), let url = folders[at].url else { return }
        let name = folders[at].name
        folders[at].tree = FileNode.tree(files)
        folders[at].count = files.count
        folders[at].items = files.map {
            Fuzzy.Item(url: url.appending(path: $0, directoryHint: .notDirectory), label: "\(name)/\($0)")
        }
    }

    /// pins and `others` first, so they win ties and show once.
    func search(_ query: String, others: [URL] = []) -> [Fuzzy.Item] {
        var seen = Set<String>()
        let loose = (pins.map { URL(fileURLWithPath: $0.path) } + others).filter { seen.insert($0.path).inserted }.map {
            Fuzzy.Item(url: $0, label: "\($0.deletingLastPathComponent().lastPathComponent)/\($0.lastPathComponent)")
        }
        let linked = folders.flatMap(\.items)
        let labels = Dictionary(linked.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
        let first = loose.map { labels[$0.url.path] ?? $0 }
        // with nothing typed, offer what was used or kept
        if query.allSatisfy(\.isWhitespace) { return Array(first.prefix(50)) }
        return Fuzzy.search(query, in: first + linked.filter { seen.insert($0.url.path).inserted })
    }

    // MARK: - pins

    func isPinned(_ url: URL) -> Bool { pins.contains { $0.path == url.path } }

    /// call while the file can be read, so the bookmark can be made.
    func togglePin(_ url: URL) {
        if isPinned(url) {
            pins.removeAll { $0.path == url.path }
        } else {
            pins.append(Pin(path: url.path, bookmark: try? url.bookmarkData(options: .withSecurityScope)))
        }
        savePins()
    }

    /// follows a file carrel renamed.
    func relocate(_ path: String, to url: URL) {
        if let at = pins.firstIndex(where: { $0.path == path }) {
            pins[at] = Pin(path: url.path, bookmark: try? url.bookmarkData(options: .withSecurityScope))
            savePins()
        }
        rescan()
    }

    /// the file behind a path, through its pin's bookmark when it has one. the caller opens it right away.
    func access(_ url: URL, _ use: (URL) -> Void) {
        var stale = false
        guard let bookmark = pins.first(where: { $0.path == url.path })?.bookmark,
              let pinned = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                    bookmarkDataIsStale: &stale),
              pinned.startAccessingSecurityScopedResource() else { return use(url) }
        use(pinned)
        pinned.stopAccessingSecurityScopedResource()
    }

    private func savePins() {
        do {
            try pinStore.save(pins)
        } catch {
            NSLog("carrel: pins not saved: \(error.localizedDescription)")
        }
    }
}
