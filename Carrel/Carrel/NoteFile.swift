// SPDX-License-Identifier: GPL-3.0-only
//
//  NoteFile.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import Observation

/// one note being edited, shared by every pane showing it, saved as you type.
@Observable
final class NoteFile {
    private(set) var url: URL
    /// why the last save failed. the text is safe in a draft meanwhile.
    private(set) var problem: String?
    private(set) var conflicted = false

    @ObservationIgnored let storage = NSTextStorage()
    @ObservationIgnored let undo = UndoManager()
    /// set on a new note, so its editor takes the cursor.
    @ObservationIgnored var wantsFocus = false
    @ObservationIgnored var onSave: (NoteFile) -> Void = { _ in }
    /// only notes in the notes folder are renamed after their first line.
    @ObservationIgnored var onRename: ((_ old: URL, _ new: URL) -> Void)?
    @ObservationIgnored private(set) var fontScale = 1.0

    @ObservationIgnored private var note: Note
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var pending: DispatchWorkItem?
    @ObservationIgnored private let settle = Settle()
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(url: URL, directory: URL) throws {
        note = try Note(url: url, directory: directory)
        self.url = url
        show(note.text)
        observer = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.edited() }
        }
        // text recovered from a draft goes to the file, or says why it can't
        if (try? TextFile.read(url)) != note.text {
            isDirty = true
            flush()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var attributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: 13 * fontScale, weight: .regular),
         .foregroundColor: NSColor.textColor]
    }

    // shortcut: the size belongs to the text, so every pane on this note zooms together.
    func zoom(to scale: Double) {
        fontScale = scale
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
    }

    private func show(_ text: String) {
        loading = true
        storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        loading = false
        undo.removeAllActions()
    }

    private func edited() {
        guard !loading, storage.editedMask.contains(.editedCharacters) else { return }
        isDirty = true
        // throttled rather than debounced, so steady typing can't put a save off
        if pending == nil {
            let work = DispatchWorkItem { [weak self] in self?.flush() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
        if onRename != nil {
            settle(after: 2) { [weak self] in self?.rename() }
        }
    }

    /// writes now. called on a timer, and whenever the note is about to go out of sight.
    func flush() {
        pending?.cancel()
        pending = nil
        guard isDirty else { return }
        write(overwriting: false)
    }

    private func write(overwriting: Bool) {
        do {
            let rewritten = try note.save(storage.string, overwriting: overwriting)
            isDirty = false
            problem = nil
            conflicted = false
            if rewritten { onSave(self) }
        } catch {
            problem = error.localizedDescription
            conflicted = error as? Note.Failure == .changedOnDisk
        }
    }

    func keepMine() { write(overwriting: conflicted) }

    func useFile() {
        note.discard()
        isDirty = false
        problem = nil
        conflicted = false
        show(note.text)
    }

    /// picks up changes made in another app.
    func reload() {
        guard !isDirty, let text = note.reload() else { return }
        show(text)
    }

    func rename() {
        flush()
        guard let onRename, problem == nil else { return }
        let old = url
        do {
            guard let new = try note.followTitle() else { return }
            url = new
            onRename(old, new)
        } catch {
            NSLog("carrel: note not renamed: \(error.localizedDescription)")
        }
    }
}
