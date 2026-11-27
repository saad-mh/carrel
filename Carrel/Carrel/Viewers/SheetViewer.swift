// SPDX-License-Identifier: GPL-3.0-only
//
//  SheetViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelEngines
import CarrelServices
import Observation
import SwiftUI

/// a workbook or delimited file as a read-only grid, parsed off the main thread.
@Observable
final class SheetViewer: DocumentViewer {
    static let extensions: Set<String> = ["xlsx", "xlsm", "xltx", "xltm", "csv", "tsv"]

    let url: URL
    private(set) var isLoading = true
    private(set) var problem: String?
    /// what was left out, ready to show.
    private(set) var missing: String?
    private(set) var names: [String] = []
    private(set) var current = 0
    var isFinding = false
    var query = ""
    private(set) var notFound = false

    @ObservationIgnored let scroll = NSScrollView()
    @ObservationIgnored private let grid = SheetGrid()
    @ObservationIgnored private var book = Workbook()
    /// where each sheet was left while looking at another.
    @ObservationIgnored private var places: [Int: NSPoint] = [:]
    /// the saved place, until the view has a size and can go there.
    @ObservationIgnored private var pending: ViewState?
    @ObservationIgnored private let state: ViewState
    @ObservationIgnored private let settle = Settle()
    @ObservationIgnored private var task: Task<Workbook, Error>?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(url: URL, state: ViewState) {
        self.url = url
        self.state = state
        pending = state

        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.5
        scroll.maxMagnification = 4
        scroll.magnification = state.zoom ?? 1
        scroll.contentView.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [grid] _ in
            MainActor.assumeIsolated { grid.needsDisplay = true }
        }

        let task = Task.detached(priority: .userInitiated) {
            let kind = url.pathExtension.lowercased()
            guard kind == "csv" || kind == "tsv" else { return try Workbook.read(url) }
            return try Delimited.parse(TextFile.read(url), separator: kind == "tsv" ? "\t" : nil,
                                       name: url.deletingPathExtension().lastPathComponent)
        }
        self.task = task
        Task { [weak self] in
            do {
                let book = try await task.value
                self?.show(book)
            } catch {
                self?.problem = error.localizedDescription
                self?.isLoading = false
            }
        }
    }

    // a closed tab stops its parse
    deinit {
        task?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func show(_ book: Workbook) {
        self.book = book
        names = book.sheets.map(\.name)
        current = min(max(state.page ?? 0, 0), book.sheets.count - 1)
        grid.show(book.sheets[current], of: book)
        var notes = [leftOut(book.missing)].compactMap { $0 }
        if book.truncated { notes.append("This file is very large, so only the first part is shown.") }
        missing = notes.isEmpty ? nil : notes.joined(separator: ". ")
        isLoading = false
        restoreWhenSettled()
    }

    func restoreWhenSettled() {
        if pending != nil { settle { [weak self] in self?.restore() } }
    }

    private func restore() {
        guard let state = pending, !isLoading, scroll.frame.height > 0 else { return }
        move(to: NSPoint(x: state.x ?? 0, y: state.y ?? 0))
        pending = nil
    }

    private func move(to point: NSPoint) {
        grid.scroll(point)
        scroll.reflectScrolledClipView(scroll.contentView)
        grid.needsDisplay = true
    }

    func select(sheet index: Int) {
        guard index != current, book.sheets.indices.contains(index) else { return }
        places[current] = scroll.contentView.bounds.origin
        current = index
        grid.show(book.sheets[index], of: book)
        move(to: places[index] ?? .zero)
    }

    var body: AnyView { AnyView(SheetView(viewer: self)) }

    func capture() -> ViewState {
        // until it has loaded and moved there, the saved place is still the right one
        guard pending == nil, problem == nil else { return state }
        let origin = scroll.contentView.bounds.origin
        return ViewState(page: current == 0 ? nil : current, x: origin.x, y: origin.y,
                         zoom: scroll.magnification == 1 ? nil : scroll.magnification)
    }

    func zoom(_ zoom: Zoom) {
        let scale = switch zoom {
        case .in: scroll.magnification * 1.15
        case .out: scroll.magnification / 1.15
        case .actual: 1.0
        case .fit: min(scroll.frame.width / max(grid.frame.width, 1), 1)
        }
        // the top left cell stays put, rather than the middle of the view
        scroll.setMagnification(scale, centeredAt: scroll.contentView.bounds.origin)
        grid.needsDisplay = true
    }

    func find() { isFinding = true }

    /// from the chosen cell onwards, through every sheet, and round to where it began.
    /// shortcut: searches on the main thread; fine up to a few hundred thousand cells.
    func search(backwards: Bool) {
        guard !query.isEmpty, !book.sheets.isEmpty else { return }
        let start = grid.cursor
        let count = book.sheets.count
        // is a cell past the starting one, in the direction of travel?
        func beyond(_ row: Int, _ column: Int) -> Bool {
            if row != start.row { return backwards ? row < start.row : row > start.row }
            return backwards ? column < start.column : column > start.column
        }
        for step in 0...count {
            let index = (current + (backwards ? count - step % count : step)) % count
            let rows = book.sheets[index].rows
            let order = backwards ? Array(rows.indices.reversed()) : Array(rows.indices)
            for row in order {
                for cell in backwards ? Array(rows[row].reversed()) : rows[row] {
                    let column = Int(cell.column)
                    // the first visit takes what lies ahead, the last what was behind
                    if step == 0, !beyond(row, column) { continue }
                    if step == count, beyond(row, column) { continue }
                    if book.text(cell).localizedCaseInsensitiveContains(query) {
                        select(sheet: index)
                        grid.reveal(.init(row: row, column: column))
                        notFound = false
                        return
                    }
                }
            }
        }
        notFound = true
    }
}

private struct SheetView: View {
    @Bindable var viewer: SheetViewer

    var body: some View {
        VStack(spacing: 0) {
            if viewer.isFinding {
                FindBar(query: $viewer.query, notFound: viewer.notFound,
                        search: { viewer.search(backwards: $0) }, close: { viewer.isFinding = false })
            }
            if let missing = viewer.missing {
                LeftOutBanner(text: missing, url: viewer.url)
            }
            if let problem = viewer.problem {
                LoadProblem(message: problem, url: viewer.url)
            } else if viewer.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Hosted(view: viewer.scroll)
                    .background(GeometryReader { proxy in
                        Color.clear
                            .onAppear { viewer.restoreWhenSettled() }
                            .onChange(of: proxy.size) { viewer.restoreWhenSettled() }
                    })
                if viewer.names.count > 1 { tabs }
            }
        }
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(viewer.names.enumerated()), id: \.offset) { index, name in
                        Button(name) { viewer.select(sheet: index) }
                            .buttonStyle(.plain)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(index == viewer.current ? Color.primary.opacity(0.1) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityAddTraits(index == viewer.current ? .isSelected : [])
                    }
                }
                .padding(4)
            }
        }
    }
}
