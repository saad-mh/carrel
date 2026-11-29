// SPDX-License-Identifier: GPL-3.0-only
//
//  PaneView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import SwiftUI
import UniformTypeIdentifiers

struct PaneView: View {
    let model: AppModel
    let paneID: UUID

    @State private var drop: DropZone?

    var body: some View {
        if let window = model.windows.window(owning: paneID), let pane = model.pane(paneID) {
            let layout = model.layout(of: window)
            VStack(spacing: 0) {
                TabBar(model: model, pane: pane,
                       focused: layout.focused == paneID && layout.panes.count > 1)
                    .onDrop(of: [.fileURL, .utf8PlainText], delegate: PaneDrop(
                        model: model, paneID: paneID, size: nil, zone: $drop))
                Divider()
                GeometryReader { proxy in
                    content(pane, closable: layout.panes.count > 1)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .overlay(alignment: drop?.alignment ?? .center) {
                            if let drop {
                                Color.accentColor.opacity(0.2)
                                    .frame(width: proxy.size.width * drop.size.width,
                                           height: proxy.size.height * drop.size.height)
                                    .allowsHitTesting(false)
                            }
                        }
                        .onDrop(of: [.fileURL, .utf8PlainText], delegate: PaneDrop(
                            model: model, paneID: paneID, size: proxy.size, zone: $drop))
                }
            }
        }
    }

    @ViewBuilder private func content(_ pane: Pane, closable: Bool) -> some View {
        if let tab = pane.activeTab {
            // one live viewer per pane; the id swaps it when the tab changes
            ViewerHost(model: model, tab: tab)
                .id("\(tab.id) \(model.reloads[tab.path, default: 0])")
        } else {
            VStack(spacing: 12) {
                Text("Drop a file here")
                    .foregroundStyle(.secondary)
                Button("Open…") {
                    model.focus(paneID)
                    model.choose()
                }
                if closable {
                    Button("Close Pane") { model.change(in: paneID) { $0.removePane(paneID) } }
                        .buttonStyle(.link)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
    }
}

extension CarrelServices.Tab {
    var name: String {
        isHistory ? "History"
            : web.map { view.title ?? $0.host() ?? "New Tab" } ?? URL(fileURLWithPath: path).lastPathComponent
    }
}

private struct TabBar: View {
    let model: AppModel
    let pane: Pane
    let focused: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(pane.tabs) { tab in
                    let name = tab.name
                    let unsaved = model.unsavedFile(at: tab.path) != nil
                        || model.openNote(at: tab.path)?.problem != nil
                    HStack(spacing: 4) {
                        Button(name) { model.change(in: tab.id) { $0.activate(tab.id) } }
                            .accessibilityValue(unsaved ? "Unsaved changes" : "")
                            .accessibilityAddTraits(tab.id == pane.active ? .isSelected : [])
                        CloseButton(name: name, unsaved: unsaved) { model.close(tab.id) }
                    }
                    .buttonStyle(.plain)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tab.id == pane.active ? Color.primary.opacity(0.1) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .help(tab.isHistory ? name : tab.path)
                    .contextMenu {
                        if let page = tab.web {
                            Button(model.isBookmarked(page) ? "Remove Bookmark" : "Bookmark") {
                                model.toggleBookmark(page, title: name)
                            }
                            .disabled(page.scheme == "about")
                            Button("Open in Default Browser") { NSWorkspace.shared.open(page) }
                                .disabled(page.scheme == "about")
                        } else if !tab.isHistory {
                            let url = URL(fileURLWithPath: tab.path)
                            Button(model.vault.isPinned(url) ? "Unpin" : "Pin") {
                                model.vault.togglePin(model.url(for: tab))
                            }
                        }
                    }
                    .onDrag { NSItemProvider(object: (PaneDrop.prefix + tab.id.uuidString) as NSString) }
                }
            }
            .padding(4)
        }
        .frame(height: 32)
        .background(focused ? Color.accentColor.opacity(0.12) : .clear)
    }
}

/// a dot while there are unsaved changes, a cross under the pointer.
private struct CloseButton: View {
    let name: String
    let unsaved: Bool
    let close: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: close) {
            Image(systemName: unsaved && !hovering ? "circle.fill" : "xmark")
                .font(.caption2)
                // same size either way, so the tab doesn't shift
                .frame(width: 12, height: 12)
                .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }
        .accessibilityLabel("Close \(name)")
    }
}

private enum DropZone: Equatable {
    case centre, edge(CarrelServices.Edge)

    var alignment: Alignment {
        switch self {
        case .centre: .center
        case .edge(.left): .leading
        case .edge(.right): .trailing
        case .edge(.top): .top
        case .edge(.bottom): .bottom
        }
    }

    var size: CGSize {
        switch self {
        case .centre: CGSize(width: 1, height: 1)
        case .edge(.left), .edge(.right): CGSize(width: 0.5, height: 1)
        case .edge(.top), .edge(.bottom): CGSize(width: 1, height: 0.5)
        }
    }

    /// the outer quarter of each side splits; the middle moves.
    init(_ point: CGPoint, in size: CGSize) {
        let x = point.x / max(size.width, 1)
        let y = point.y / max(size.height, 1)
        if x < 0.25 { self = .edge(.left) }
        else if x > 0.75 { self = .edge(.right) }
        else if y < 0.25 { self = .edge(.top) }
        else if y > 0.75 { self = .edge(.bottom) }
        else { self = .centre }
    }
}

private struct PaneDrop: DropDelegate {
    static let prefix = "carrel-tab:"

    let model: AppModel
    let paneID: UUID
    /// nil on the tab bar, where a drop never splits.
    let size: CGSize?
    @Binding var zone: DropZone?

    private func target(_ info: DropInfo) -> DropZone {
        size.map { DropZone(info.location, in: $0) } ?? .centre
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        zone = target(info)
        return nil
    }

    func dropExited(info: DropInfo) {
        zone = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let target = target(info)
        zone = nil
        // itemProviders(for:) also returns tab drags, so ask what the drag holds first
        let files = info.hasItemsConforming(to: [.fileURL]) ? info.itemProviders(for: [.fileURL]) : []
        if !files.isEmpty {
            for provider in files {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if case .edge(let edge) = target {
                            model.open(url, splitting: paneID, edge: edge)
                        } else {
                            model.open([url], in: paneID)
                        }
                    }
                }
            }
            return true
        }
        guard let provider = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String, text.hasPrefix(Self.prefix),
                  let tab = UUID(uuidString: String(text.dropFirst(Self.prefix.count))) else { return }
            Task { @MainActor in
                if case .edge(let edge) = target {
                    model.move(tab, to: paneID, edge: edge)
                } else {
                    model.move(tab, to: paneID)
                }
            }
        }
        return true
    }
}
