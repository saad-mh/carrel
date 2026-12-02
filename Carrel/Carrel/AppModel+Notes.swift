// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel+Notes.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices

/// open notes, the notes folder, and new notes.
extension AppModel {
    private static let folderKey = "notesFolder"

    private static func key(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    /// the shared copy of the note, loaded if need be.
    func note(_ url: URL) throws -> NoteFile {
        let key = Self.key(url)
        if let file = notes[key] {
            file.reload()
            return file
        }
        let file = try NoteFile(url: url, directory: directory)
        // an atomic save makes a new file on disk
        file.onSave = { [weak self] file in self?.refreshBookmarks(file.url) }
        if let root = notesFolder,
           Self.key(url.deletingLastPathComponent()) == Self.key(root.appending(path: "Notes")) {
            file.onRename = { [weak self] in self?.renamed($0, to: $1) }
        }
        notes[key] = file
        return file
    }

    func openNote(at path: String) -> NoteFile? { notes[Self.key(URL(fileURLWithPath: path))] }

    /// lets go of notes no tab shows any more, once they are written.
    func releaseNotes(keeping paths: [String]) {
        let open = Set(paths.map { Self.key(URL(fileURLWithPath: $0)) })
        for (key, file) in notes where !open.contains(key) && file !== quickNote {
            // out of the table first: writing refreshes bookmarks, which comes back here
            notes[key] = nil
            file.flush()
        }
    }

    private func renamed(_ old: URL, to new: URL) {
        notes[Self.key(new)] = notes.removeValue(forKey: Self.key(old))
        relocate(old.path, to: new)
    }

    // MARK: - the notes folder

    /// the chosen folder, or else the first linked one.
    var notesFolder: URL? { notesRoot ?? vault.folders.lazy.compactMap(\.url).first }

    /// the folder chosen for notes, with sandbox access held while carrel runs.
    static func restoreNotesFolder() -> URL? {
        var stale = false
        guard let bookmark = UserDefaults.standard.data(forKey: folderKey),
              let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                 bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(fresh, forKey: folderKey)
        }
        return url
    }

    @discardableResult
    func chooseNotesFolder() -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose a folder for your notes. Carrel puts them in a Notes folder inside it."
        panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope)
            UserDefaults.standard.set(bookmark, forKey: Self.folderKey)
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
        _ = url.startAccessingSecurityScopedResource()
        notesRoot = url
        return url
    }

    /// a new empty note in the notes folder, asking for the folder the first time.
    func createNote() -> URL? {
        if let root = notesRoot, !FileManager.default.fileExists(atPath: root.path) { notesRoot = nil }
        guard let root = notesFolder ?? chooseNotesFolder() else { return nil }
        do {
            let url = try Note.create(in: root.appending(path: "Notes"))
            try note(url).wantsFocus = true
            vault.rescan()
            return url
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    /// the marks of a pdf as a new note, opened for revising.
    func exportMarks(title: String, _ excerpts: [Revision.Excerpt]) {
        guard let url = createNote() else { return }
        do {
            try Revision.markdown(title: "Highlights from \(title)", excerpts).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        open([url], recent: false)
    }

    func newNote() {
        if let url = createNote() { open([url], recent: false) }
    }

    /// saves a pasted image into the notes folder. nil for notes kept elsewhere,
    /// where a link into the folder would break as soon as either moved.
    func addImage(_ data: Data, ext: String, to file: NoteFile) -> String? {
        guard let root = notesFolder, Self.key(file.url).hasPrefix(Self.key(root) + "/") else {
            let alert = NSAlert()
            alert.messageText = "Images can't be pasted into this note"
            alert.informativeText = "Pasted images are kept with notes in your notes folder."
            alert.runModal()
            return nil
        }
        do {
            return try Note.addImage(data, ext: ext, root: root.resolvingSymlinksInPath(),
                                     note: file.url.resolvingSymlinksInPath())
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }
}
