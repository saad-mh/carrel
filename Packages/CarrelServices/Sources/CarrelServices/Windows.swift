// SPDX-License-Identifier: GPL-3.0-only
//
//  Windows.swift
//  CarrelServices
//
//  Created by Saad on 29/11/26.
//

import Foundation

public struct WindowState: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var layout: Layout
    /// as appkit writes a rect. nil until the window has been on screen.
    public var frame: String?

    public init(id: UUID = UUID(), layout: Layout = Layout(), frame: String? = nil) {
        self.id = id
        self.layout = layout
        self.frame = frame
    }
}

public struct ClosedWindow: Codable, Equatable, Identifiable, Sendable {
    public var window: WindowState
    public var closed: Date
    public var id: UUID { window.id }
}

/// every window's layout, and the ones closed lately.
public struct Windows: Codable, Equatable, Sendable {
    static let keptClosed = 10
    static let keptDays = 30

    /// never empty.
    public private(set) var open: [WindowState]
    /// newest first.
    public private(set) var closed: [ClosedWindow]
    /// the window that has, or last had, the keyboard.
    public private(set) var current: UUID

    public init(_ layout: Layout = Layout()) {
        let window = WindowState(layout: layout)
        open = [window]
        closed = []
        current = window.id
    }

    public var currentLayout: Layout {
        get { self[current] ?? open[0].layout }
        set { self[current] = newValue }
    }

    /// setting a window that is not open does nothing.
    public subscript(window: UUID) -> Layout? {
        get { open.first { $0.id == window }?.layout }
        set {
            guard let newValue, let index = open.firstIndex(where: { $0.id == window }) else { return }
            open[index].layout = newValue
        }
    }

    public var tabs: [Tab] { open.flatMap { $0.layout.panes.flatMap(\.tabs) } }

    public func tab(_ id: UUID) -> Tab? { tabs.first { $0.id == id } }

    /// the open window that is, or holds, this window, pane, split or tab.
    public func window(owning id: UUID) -> UUID? {
        open.first { window in
            window.id == id || window.layout.root.splitIDs.contains(id)
                || window.layout.panes.contains { $0.id == id || $0.tabs.contains { $0.id == id } }
        }?.id
    }

    public mutating func focus(_ window: UUID) {
        if self[window] != nil { current = window }
    }

    public mutating func setFrame(_ frame: String, for window: UUID) {
        guard let index = open.firstIndex(where: { $0.id == window }) else { return }
        open[index].frame = frame
    }

    public mutating func updateAll(_ change: (inout Layout) -> Void) {
        for index in open.indices { change(&open[index].layout) }
    }

    @discardableResult
    public mutating func add() -> UUID {
        let window = WindowState()
        open.append(window)
        current = window.id
        return window.id
    }

    // MARK: - closing and reopening

    /// the last window stays. `keep` remembers it, unless it had nothing in it.
    public mutating func close(_ id: UUID, keep: Bool = true, historyDays: Int = 0, now: Date = Date()) {
        guard open.count > 1, let index = open.firstIndex(where: { $0.id == id }) else { return }
        let window = open.remove(at: index)
        if current == id { current = open[max(index - 1, 0)].id }
        if keep && !window.layout.panes.allSatisfy(\.tabs.isEmpty) {
            closed.insert(ClosedWindow(window: window, closed: now), at: 0)
        }
        prune(historyDays: historyDays, now: now)
    }

    @discardableResult
    public mutating func reopen(_ id: UUID) -> UUID? {
        guard let index = closed.firstIndex(where: { $0.id == id }) else { return nil }
        let window = closed.remove(at: index).window
        open.append(window)
        current = window.id
        return window.id
    }

    public mutating func forget(_ id: UUID) { closed.removeAll { $0.id == id } }
    public mutating func forgetClosed() { closed = [] }

    /// the shorter of `keptDays` and the history's own retention, where zero means forever.
    public mutating func prune(historyDays: Int = 0, now: Date = Date()) {
        let days = historyDays > 0 ? min(historyDays, Self.keptDays) : Self.keptDays
        let oldest = now.addingTimeInterval(-Double(days) * 86_400)
        closed.removeAll { $0.closed < oldest }
        closed = Array(closed.prefix(Self.keptClosed))
    }

    // MARK: - between windows

    /// a tab dropped on a pane, which may be in another window.
    public mutating func move(_ tab: UUID, to pane: UUID, edge: Edge? = nil) {
        guard let from = window(owning: tab), let to = window(owning: pane) else { return }
        guard from != to else {
            self[to]?.move(tab, to: pane, edge: edge)
            current = to
            return
        }
        guard let moved = self.tab(tab), var target = self[to], target.place(moved, in: pane, edge: edge) else { return }
        self[from]?.close(tab)
        self[to] = target
        current = to
    }

    /// fixes what a hand-edited or damaged session could break.
    public mutating func repair() {
        var seen: Set<UUID> = []
        open = open.filter { seen.insert($0.id).inserted }
        closed = closed.filter { seen.insert($0.id).inserted }
        if open.isEmpty { open = [WindowState()] }
        for index in open.indices { open[index].layout.repair() }
        for index in closed.indices { closed[index].window.layout.repair() }
        if self[current] == nil { current = open[0].id }
    }
}
