// SPDX-License-Identifier: GPL-3.0-only
//
//  Tips.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import SwiftUI

/// said once, the first time a feature is used.
enum Tip: String {
    case note = "Notes save as you type. ⇧⌘E switches between text and reading view."
    case split = "Drag a divider to resize, or double-click it to even things out."
    case annotate = "⌘S writes marks into the PDF. The original is kept, and File can restore it."
    case web = "⌘L types an address, and ⌘D bookmarks the page."
    case speech = "⌥⌘R stops reading. Speed and pause are in the bar below."
    case switcher = "Pin a file from its tab to keep it close."
    case folder = "⌘K finds any file in your folders by a few letters."

    static let seenKey = "seenTips"
}

/// watches the workspace, so features need not know about tips.
struct Tips: ViewModifier {
    let model: AppModel
    let window: UUID
    let shown: Bool
    @AppStorage(Tip.seenKey) private var seen = ""
    @State private var showing: Tip?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.notes.count) { old, new in if new > old { teach(.note) } }
            .onChange(of: model.layout(of: window).panes.count) { old, new in if new > old { teach(.split) } }
            .onChange(of: model.unsaved.count) { old, new in if new > old { teach(.annotate) } }
            .onChange(of: model.layout(of: window).panes.flatMap(\.tabs).filter { $0.web != nil }.count) { old, new in
                if new > old { teach(.web) }
            }
            .onChange(of: model.speaker.isActive) { _, active in if active { teach(.speech) } }
            // once the switcher closes, so it doesn't cover the tip
            .onChange(of: model.switching) { old, new in if old == window, new == nil { teach(.switcher) } }
            .onChange(of: model.vault.folders.count) { old, new in if new > old { teach(.folder) } }
            .overlay(alignment: .bottomTrailing) {
                if let showing {
                    HStack(alignment: .firstTextBaseline) {
                        Text(showing.rawValue)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { self.showing = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Dismiss tip")
                    }
                    .padding(12)
                    .frame(maxWidth: 320)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .shadow(radius: 6, y: 2)
                    .padding(16)
                }
            }
            .task(id: showing) {
                guard showing != nil else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { showing = nil }
            }
    }

    private func teach(_ tip: Tip) {
        // in the window being used, not every one
        guard shown, model.windows.current == window else { return }
        var names = Set(seen.split(separator: ",").map(String.init))
        guard names.insert("\(tip)").inserted else { return }
        seen = names.sorted().joined(separator: ",")
        showing = tip
        AccessibilityNotification.Announcement(tip.rawValue).post()
    }
}
