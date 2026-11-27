// SPDX-License-Identifier: GPL-3.0-only
//
//  AppCommands.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import SwiftUI

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.choose() }
                .keyboardShortcut("o")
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
            Button("Save") { if let file = pdf?.file { model.save(file) } }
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
        }
        CommandGroup(before: .toolbar) {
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
        CommandMenu("Annotate") {
            Button("Highlight") { pdf?.view.mark(.highlight) }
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
            ForEach(Preset.allCases, id: \.self) { preset in
                Button(preset.rawValue) { model.change { $0.apply(preset) } }
            }
        }
    }

    private var pdf: PDFViewer? { model.focusedViewer as? PDFViewer }

    private func arm(_ tool: Tool) {
        guard let view = pdf?.view, view.file.canAnnotate else { return }
        view.tool = view.tool == tool ? nil : tool
    }
}

private extension Node {
    var splitIDs: [UUID] {
        guard case .split(let split) = self else { return [] }
        return [split.id] + split.children.flatMap(\.splitIDs)
    }
}
