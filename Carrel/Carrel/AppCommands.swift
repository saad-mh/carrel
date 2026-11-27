// SPDX-License-Identifier: GPL-3.0-only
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
}

private extension Node {
    var splitIDs: [UUID] {
        guard case .split(let split) = self else { return [] }
        return [split.id] + split.children.flatMap(\.splitIDs)
    }
}
