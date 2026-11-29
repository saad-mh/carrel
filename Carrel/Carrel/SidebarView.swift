// SPDX-License-Identifier: GPL-3.0-only
//
//  SidebarView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import SwiftUI

/// pins and the linked folders as trees.
struct SidebarView: View {
    let model: AppModel

    @State private var query = ""

    var body: some View {
        let vault = model.vault
        List {
            if !query.isEmpty {
                ForEach(vault.search(query), id: \.url) { item in
                    FileRow(model: model, url: item.url, name: item.url.lastPathComponent)
                }
            } else {
                Button { model.openHistory() } label: {
                    Label("History", systemImage: "clock")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !vault.pins.isEmpty {
                    Section("Pins") {
                        ForEach(vault.pins, id: \.path) { pin in
                            let url = URL(fileURLWithPath: pin.path)
                            FileRow(model: model, url: url, name: url.lastPathComponent)
                        }
                    }
                }
                if !model.bookmarks.isEmpty {
                    Section("Bookmarks") {
                        ForEach(model.bookmarks, id: \.url) { BookmarkRow(model: model, bookmark: $0) }
                    }
                }
                Section("Folders") {
                    ForEach(vault.folders) { folder in
                        FolderRows(model: model, folder: folder)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search folders")
        .safeAreaInset(edge: .bottom) {
            Button("Add Folder…", systemImage: "folder.badge.plus") { vault.choose() }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                // rows scroll underneath
                .background(.bar)
        }
    }
}

private struct BookmarkRow: View {
    let model: AppModel
    let bookmark: Bookmark

    var body: some View {
        Button { URL(string: bookmark.url).map { model.openWeb($0) } } label: {
            Label(bookmark.title, systemImage: "globe")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(bookmark.url)
        .contextMenu {
            Button("Remove Bookmark") { URL(string: bookmark.url).map { model.toggleBookmark($0, title: "") } }
        }
    }
}

private struct FolderRows: View {
    let model: AppModel
    let folder: VaultModel.Folder

    @State private var open = true

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            if let root = folder.url {
                OutlineGroup(folder.tree, children: \.children) { node in
                    let url = root.appending(path: node.path, directoryHint: .notDirectory)
                    if node.children == nil {
                        FileRow(model: model, url: url, name: node.name)
                    } else {
                        Label(node.name, systemImage: "folder").lineLimit(1)
                    }
                }
                if folder.count == VaultScan.limit {
                    Text("Only the first \(VaultScan.limit.formatted()) files are listed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("This folder can't be reached.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            Label(folder.name, systemImage: "folder")
                .lineLimit(1)
                .help(folder.path)
                .contextMenu {
                    if let url = folder.url {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                    Button("Remove from Sidebar") { model.vault.remove(folder.path) }
                }
        }
    }
}

private struct FileRow: View {
    let model: AppModel
    let url: URL
    let name: String

    var body: some View {
        Button { model.openFromVault(url) } label: {
            Label(name, systemImage: "doc")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.path)
        .onDrag { NSItemProvider(object: url as NSURL) }
        .contextMenu {
            Button(model.vault.isPinned(url) ? "Unpin" : "Pin") {
                model.vault.access(url) { model.vault.togglePin($0) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}
