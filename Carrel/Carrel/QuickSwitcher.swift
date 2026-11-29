// SPDX-License-Identifier: GPL-3.0-only
//
//  QuickSwitcher.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import SwiftUI

/// ⌘K: type part of a name, press return.
struct QuickSwitcher: View {
    let model: AppModel

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Fuzzy.Item] = []
    @State private var selected = 0
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("Open a file", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .padding(12)
                .focused($typing)
                .onSubmit { open(selected) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
            Divider()
            if results.isEmpty {
                Text(!query.isEmpty ? "No matching files"
                     : model.vault.folders.isEmpty ? "Add a folder in the sidebar to search it here."
                     : "Type to search your folders.")
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                list
            }
        }
        .frame(width: 520, height: 360)
        .onAppear { typing = true }
        .onExitCommand { dismiss() }
        .onChange(of: query, initial: true) {
            let open = model.layout.panes.flatMap(\.tabs).filter { $0.web == nil && !$0.isHistory }.map { URL(fileURLWithPath: $0.path) }
            results = model.vault.search(query, others: model.recents + open)
            selected = 0
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.url) { index, item in
                        Button { open(index) } label: {
                            VStack(alignment: .leading) {
                                Text(item.url.lastPathComponent)
                                Text(item.label).font(.caption).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(index == selected ? Color.accentColor.opacity(0.25) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(index == selected ? .isSelected : [])
                    }
                }
                .padding(4)
            }
            .onChange(of: selected) {
                if results.indices.contains(selected) { scroll.scrollTo(results[selected].url) }
            }
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        selected = min(max(selected + step, 0), max(results.count - 1, 0))
        return .handled
    }

    private func open(_ index: Int) {
        guard results.indices.contains(index) else { return }
        let url = results[index].url
        dismiss()
        model.openFromVault(url)
    }
}
