// SPDX-License-Identifier: GPL-3.0-only
//
//  HistoryView.swift
//  Carrel
//
//  Created by Saad on 29/11/26.
//

import AppKit
import CarrelServices
import Observation
import SwiftUI

/// the history tab.
@Observable
final class HistoryViewer: DocumentViewer {
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let tab: UUID

    var query = ""
    var kinds: Set<HistoryKind> = []
    var sort = HistorySort.recent
    private(set) var searchRequests = 0

    init(tab: UUID, model: AppModel) {
        self.tab = tab
        self.model = model
    }

    var body: AnyView {
        guard let model else { return AnyView(EmptyView()) }
        return AnyView(HistoryList(model: model, viewer: self, tab: tab))
    }

    func capture() -> ViewState { ViewState() }
    func zoom(_ zoom: Zoom) {}
    func find() { searchRequests += 1 }
}

private struct HistoryList: View {
    let model: AppModel
    @Bindable var viewer: HistoryViewer
    let tab: UUID

    @FocusState private var searching: Bool

    var body: some View {
        let entries = model.log.matching(viewer.kinds, query: viewer.query, sort: viewer.sort)
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    TextField("Search history", text: $viewer.query)
                        .textFieldStyle(.roundedBorder)
                        .focused($searching)
                    Picker("Sort", selection: $viewer.sort) {
                        Text("Recent").tag(HistorySort.recent)
                        Text("Most Opened").tag(HistorySort.most)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Button("Clear All…") { model.confirmClearingLog() }
                        .disabled(model.log.entries.isEmpty)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(HistoryKind.allCases, id: \.self) { kind in
                            Toggle(isOn: Binding(
                                get: { viewer.kinds.contains(kind) },
                                set: { on in
                                    if on { viewer.kinds.insert(kind) } else { viewer.kinds.remove(kind) }
                                })) {
                                Label(kind.name, systemImage: kind.symbol)
                            }
                            .toggleStyle(.button)
                        }
                    }
                }
            }
            .controlSize(.small)
            .padding(8)
            Divider()
            if entries.isEmpty {
                Text(model.log.entries.isEmpty ? "Files and pages you open show up here." : "Nothing matches.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if viewer.sort == .recent {
                        ForEach(History.days(entries), id: \.day) { group in
                            Section(Self.title(group.day)) { rows(group.entries) }
                        }
                    } else {
                        rows(entries)
                    }
                }
            }
        }
        .onChange(of: viewer.searchRequests) { searching = true }
    }

    private func rows(_ entries: [HistoryEntry]) -> some View {
        ForEach(entries) {
            HistoryRow(model: model, entry: $0, tab: tab, grouped: viewer.sort == .recent)
        }
    }

    private static func title(_ day: Date) -> String {
        let format = DateFormatter()
        format.dateStyle = .full
        format.doesRelativeDateFormatting = true
        return format.string(from: day)
    }
}

private struct HistoryRow: View {
    let model: AppModel
    let entry: HistoryEntry
    let tab: UUID
    /// under a day heading, so the time alone will do.
    let grouped: Bool

    @State private var missing = false

    private var web: Bool { entry.kind == .web }

    private var place: String {
        if web { return URL(string: entry.location)?.host() ?? entry.location }
        let folder = URL(fileURLWithPath: entry.location).deletingLastPathComponent().path
        // the sandbox's home is not the user's, so abbreviate by name
        let home = "/Users/" + NSUserName()
        return folder == home || folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }

    private func check() { missing = !web && !model.fileExists(entry) }

    var body: some View {
        Button { model.reopen(entry, from: tab) } label: {
            HStack(spacing: 8) {
                Image(systemName: entry.kind.symbol)
                    .foregroundStyle(entry.kind.tint)
                    .frame(width: 20)
                    .accessibilityLabel(entry.kind.name)
                VStack(alignment: .leading) {
                    Text(entry.title)
                    Text(missing ? "\(place), moved or deleted" : place)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer()
                Text(entry.opened, format: grouped
                     ? .dateTime.hour().minute() : .dateTime.day().month().hour().minute())
                Text("\(entry.count)×")
                    .monospacedDigit()
                    .frame(minWidth: 32, alignment: .trailing)
                    .accessibilityLabel("Opened \(entry.count) times")
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(missing ? 0.5 : 1)
        .help(entry.location)
        .task(id: entry) { check() }
        // files come and go while carrel is in the background
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            check()
        }
        .contextMenu {
            Button("Open in New Tab") { model.reopen(entry, from: tab) }
                .disabled(missing)
            Button("Open in Split") { model.reopen(entry, from: tab, split: true) }
                .disabled(missing)
            if web {
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.location, forType: .string)
                }
            } else {
                Button("Reveal in Finder") { model.reveal(entry) }
                    .disabled(missing)
            }
            Divider()
            Button("Remove from History") {
                // "most opened" shows one row for all of a location's entries
                model.editLog { grouped ? $0.remove(entry.id) : $0.removeAll(at: entry.location) }
                model.saveLog()
            }
        }
    }
}

private extension HistoryKind {
    var name: String {
        switch self {
        case .pdf: "PDF"
        case .word: "Word"
        case .sheet: "Sheet"
        case .slides: "Slides"
        case .text: "Text"
        case .image: "Image"
        case .note: "Note"
        case .web: "Web"
        }
    }

    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .word: "doc.text"
        case .sheet: "tablecells"
        case .slides: "rectangle.on.rectangle"
        case .text: "text.alignleft"
        case .image: "photo"
        case .note: "note.text"
        case .web: "globe"
        }
    }

    var tint: Color {
        switch self {
        case .pdf: .red
        case .word: .blue
        case .sheet: .green
        case .slides: .orange
        case .text: .gray
        case .image: .purple
        case .note: .yellow
        case .web: .teal
        }
    }
}
