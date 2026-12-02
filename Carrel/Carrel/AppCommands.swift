// SPDX-License-Identifier: GPL-3.0-only
//
//  AppCommands.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import Sparkle
import SwiftUI
import WebKit

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            AboutButton()
            if let updates = Updates.updater {
                Button("Check for Updates…") { updates.checkForUpdates(nil) }
            }
        }
        SidebarCommands()
        CommandGroup(replacing: .help) {
            Button("Carrel Playground") { model.openPlayground() }
            if let url = Updates.problemURL {
                Button("Report a Problem…") { NSWorkspace.shared.open(url) }
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Window") { model.newWindow() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Reopen Closed Window") { model.reopenWindow() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(model.windows.closed.isEmpty)
            Divider()
            Button("New Note") { model.newNote() }
                .keyboardShortcut("n")
            Button("Open…") { model.choose() }
                .keyboardShortcut("o")
            Button("Quick Open…") {
                model.showWindow()
                model.switching = model.windows.current
            }
                .keyboardShortcut("k")
            Button("Add Folder…") { model.vault.choose() }
            Menu("Open Recent") {
                ForEach(model.recents, id: \.self) { url in
                    Button(url.lastPathComponent) { model.open([url]) }
                }
                Divider()
                Button("Clear Menu") { model.clearRecents() }
                    .disabled(model.recents.isEmpty)
            }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                if let file = pdf?.file { model.save(file) }
                note?.file.flush()
            }
                .keyboardShortcut("s")
            Button("Save a Copy…") { if let file = pdf?.file { model.saveCopy(file) } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Revert to Original…") { if let file = pdf?.file { model.revert(file) } }
            Button("Show Original in Finder") { if let file = pdf?.file { model.showOriginal(file) } }
            Button("Delete Original Backup…") { if let file = pdf?.file { model.deleteOriginal(file) } }
            Divider()
            Button("Close Tab") { model.closeFocused() }
                .keyboardShortcut("w")
        }
        CommandGroup(after: .textEditing) {
            Button("Find…") { model.focusedViewer?.find() }
                .keyboardShortcut("f")
            Button("Find and Replace…") { note?.replace() }
                .keyboardShortcut("f", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            Button("Show History") { model.openHistory() }
                .keyboardShortcut("y")
            Divider()
            Button("Zoom In") { model.focusedViewer?.zoom(.in) }
                .keyboardShortcut("+")
            Button("Zoom Out") { model.focusedViewer?.zoom(.out) }
                .keyboardShortcut("-")
            Button("Actual Size") { model.focusedViewer?.zoom(.actual) }
                .keyboardShortcut("0")
            Button("Zoom to Fit") { model.focusedViewer?.zoom(.fit) }
                .keyboardShortcut("9")
            Divider()
        }
        CommandMenu("Format") {
            Button("Bold") { note?.wrap("**") }
                .keyboardShortcut("b")
            Button("Italic") { note?.wrap("*") }
                .keyboardShortcut("i")
            Button("Link") { note?.link() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Divider()
            Button("Heading") { note?.prefix(.heading) }
            Button("Bulleted List") { note?.prefix(.bullet) }
            Button("Numbered List") { note?.prefix(.number) }
            Button("Task List") { note?.prefix(.task) }
            Button("Quote") { note?.prefix(.quote) }
            Divider()
            Button("Reading View") { note?.toggleReading() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandMenu("Annotate") {
            Button("Highlight") { arm(.highlight) }
                .keyboardShortcut("h", modifiers: [.command, .control])
            Button("Underline") { pdf?.view.mark(.underline) }
                .keyboardShortcut("u", modifiers: [.command, .control])
            Button("Strikethrough") { pdf?.view.mark(.strikethrough) }
                .keyboardShortcut("t", modifiers: [.command, .control])
            Divider()
            Button("Add Note") { arm(.note) }
                .keyboardShortcut("n", modifiers: [.command, .control])
            Button("Draw") { arm(.pen) }
                .keyboardShortcut("p", modifiers: [.command, .control])
            Divider()
            Button("Export Highlights and Notes…") { pdf?.export() }
                .disabled(pdf == nil)
        }
        CommandMenu("Speech") {
            // the same key starts and stops
            Button(model.speaker.isActive ? "Stop Reading" : "Read Aloud") {
                if model.speaker.isActive { model.speaker.stop() } else { model.readAloud() }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            Button(model.speaker.isPaused ? "Resume" : "Pause") { model.speaker.togglePause() }
                .disabled(!model.speaker.isActive)
            Divider()
            SpeedPicker(speaker: model.speaker)
        }
        CommandMenu("Web") {
            Button("New Web Tab") { model.newWebTab() }
                .keyboardShortcut("t")
            Button("Open Address") { web?.editAddress() }
                .keyboardShortcut("l")
            Divider()
            Button("Back") { web?.view.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { web?.view.goForward() }
                .keyboardShortcut("]")
            Button("Reload Page") { web?.reload() }
                .keyboardShortcut("r")
            Divider()
            Button("Bookmark Page") { web?.toggleBookmark() }
                .keyboardShortcut("d")
        }
        CommandMenu("Layout") {
            Button("Split Pane") {
                model.change { $0.split($0.focused, edge: .right) }
            }
            .keyboardShortcut("\\")
            .disabled(!model.layout.canSplit)
            Button("Even Out Panes") {
                model.change { layout in
                    for id in layout.root.splitIDs { layout.evenOut(id) }
                }
            }
            Divider()
            Button("Show Next Tab") { model.change { $0.cycleTab(by: 1) } }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Show Previous Tab") { model.change { $0.cycleTab(by: -1) } }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("Focus Next Pane") { model.change { $0.focusNextPane() } }
                .keyboardShortcut("]", modifiers: [.command, .option])
                .disabled(model.layout.panes.count < 2)
            Button("Move Tab to Next Pane") { model.change { $0.moveTabToNextPane() } }
                .keyboardShortcut("]", modifiers: [.command, .control])
                .disabled(model.layout.panes.count < 2)
            Divider()
            ForEach(Preset.allCases, id: \.self) { preset in
                Button(preset.rawValue) { model.change { $0.apply(preset) } }
            }
        }
    }

    private var pdf: PDFViewer? { model.focusedViewer as? PDFViewer }
    private var note: NoteViewer? { model.focusedViewer as? NoteViewer }
    private var web: WebViewer? { model.focusedViewer as? WebViewer }

    private func arm(_ tool: Tool) {
        guard let view = pdf?.view, view.file.canAnnotate else { return }
        view.tool = view.tool == tool ? nil : tool
    }
}
