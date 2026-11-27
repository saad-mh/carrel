// SPDX-License-Identifier: GPL-3.0-only
//
//  DocxViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelEngines
import CarrelServices
import Observation
import SwiftUI
import WebKit

/// a word document in the reading view, parsed off the main thread.
@Observable
final class DocxViewer: DocumentViewer {
    let url: URL
    private(set) var isLoading = true
    private(set) var problem: String?
    /// what was left out, ready to show.
    private(set) var missing: String?
    var isFinding = false
    var query = ""
    private(set) var notFound = false

    @ObservationIgnored let reader = ReadingView()
    @ObservationIgnored private let state: ViewState
    @ObservationIgnored private var task: Task<(body: String, missing: [String: Int]), Error>?

    init(url: URL, state: ViewState) {
        self.url = url
        self.state = state
        reader.view.pageZoom = state.zoom ?? 1
        let task = Task.detached(priority: .userInitiated) {
            let document = try Docx.read(url)
            return (body: DocxHTML.body(document), missing: document.missing)
        }
        self.task = task
        Task { [weak self] in
            do {
                let loaded = try await task.value
                self?.show(loaded.body, missing: loaded.missing)
            } catch {
                self?.problem = error.localizedDescription
                self?.isLoading = false
            }
        }
    }

    // a closed tab stops its parse
    deinit {
        task?.cancel()
    }

    private func show(_ body: String, missing: [String: Int]) {
        reader.show(body: body, scrollingTo: state.y)
        let total = missing.values.reduce(0, +)
        if total > 0 {
            let kinds = missing.sorted { $0.key < $1.key }.map { "\($0.key.lowercased()) (\($0.value))" }
            self.missing = "\(total) \(total == 1 ? "item" : "items") not shown: \(kinds.joined(separator: ", "))"
        }
        isLoading = false
    }

    var body: AnyView { AnyView(DocxView(viewer: self)) }

    func capture() -> ViewState {
        // until it has loaded, the saved place is still the right one
        guard !isLoading, problem == nil else { return state }
        reader.refreshScroll()
        let zoom = reader.view.pageZoom
        return ViewState(y: reader.scrollY, zoom: zoom == 1 ? nil : zoom)
    }

    func zoom(_ zoom: Zoom) {
        switch zoom {
        case .in: reader.view.pageZoom = min(reader.view.pageZoom * 1.15, 4)
        case .out: reader.view.pageZoom = max(reader.view.pageZoom / 1.15, 0.5)
        case .actual, .fit: reader.view.pageZoom = 1
        }
    }

    func find() { isFinding = true }

    func search(backwards: Bool = false) {
        guard !query.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        reader.view.find(query, configuration: configuration) { [weak self] result in
            self?.notFound = !result.matchFound
        }
    }
}

private struct DocxView: View {
    @Bindable var viewer: DocxViewer
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            if viewer.isFinding {
                findBar
                Divider()
            }
            if let missing = viewer.missing {
                HStack {
                    Text(missing).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    OpenExternallyButton(url: viewer.url)
                }
                .font(.callout)
                .padding(8)
                .background(Color.yellow.opacity(0.2))
                Divider()
            }
            if let problem = viewer.problem {
                VStack(spacing: 12) {
                    Text(problem)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    OpenExternallyButton(url: viewer.url)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewer.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Hosted(view: viewer.reader.view)
            }
        }
    }

    private var findBar: some View {
        HStack(spacing: 6) {
            TextField("Find", text: $viewer.query)
                .textFieldStyle(.roundedBorder)
                .focused($typing)
                .onSubmit {
                    viewer.search()
                    typing = true
                }
                .onExitCommand { viewer.isFinding = false }
            if viewer.notFound {
                Text("Not found").foregroundStyle(.secondary)
            }
            Button { viewer.search(backwards: true) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Find Previous")
            Button { viewer.search() } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Find Next")
            Button("Done") { viewer.isFinding = false }
        }
        .padding(6)
        .onAppear { typing = true }
    }
}
