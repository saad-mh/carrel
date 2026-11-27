// SPDX-License-Identifier: GPL-3.0-only
//
//  QuickNote.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let quickNote = Self("quickNote", default: .init(.space, modifiers: [.option]))
}

/// a floating note, opened from any app by a global shortcut.
final class QuickNote: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var panel: Panel?
    private var viewer: NoteViewer?

    init(model: AppModel) {
        self.model = model
        super.init()
        model.quickViewer = { [weak self] in
            self?.panel?.isKeyWindow == true ? self?.viewer : nil
        }
    }

    /// opens a new note, or puts the open one away if it already has the keyboard.
    func toggle() {
        if let panel {
            if panel.isKeyWindow { panel.close() } else { panel.makeKeyAndOrderFront(nil) }
            return
        }
        guard let url = model.createNote(), let file = try? model.note(url) else { return }
        file.wantsFocus = true
        model.quickNote = file
        let viewer = NoteViewer(file: file, state: ViewState(), model: model)

        // non-activating, so it floats over the app in use without bringing carrel forward
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                          styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.title = "Quick Note"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        viewer.textView.onEscape = { [weak panel] in panel?.close() }
        panel.contentView = NSHostingView(rootView: viewer.body)
        panel.setContentSize(NSSize(width: 440, height: 300))
        panel.center()
        self.panel = panel
        self.viewer = viewer
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let file = model.quickNote else { return }
        file.rename()
        // an untouched note is not worth keeping
        if file.storage.length == 0, file.problem == nil,
           !model.layout.panes.flatMap(\.tabs).contains(where: { $0.path == file.url.path }) {
            try? FileManager.default.removeItem(at: file.url)
        }
        panel?.contentView = nil
        panel = nil
        viewer = nil
        model.quickNote = nil
        model.releaseNotes(keeping: model.layout.panes.flatMap(\.tabs).map(\.path))
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }

        // the menu bar belongs to the other app, so the editing keys are handled here
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if super.performKeyEquivalent(with: event) { return true }
            guard !NSApp.isActive else { return false }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if flags == .command, key == "w" {
                close()
                return true
            }
            let actions: [String: Selector] = [
                "x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
                "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)),
            ]
            if flags == .command, let action = actions[key] { return NSApp.sendAction(action, to: nil, from: self) }
            guard key == "z", flags == .command || flags == [.command, .shift],
                  let undo = (firstResponder as? NSTextView)?.undoManager else { return false }
            if flags.contains(.shift) { undo.redo() } else { undo.undo() }
            return true
        }
    }
}
