// SPDX-License-Identifier: GPL-3.0-only
//
//  Layout.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// where a document was left. every field optional: nil means the viewer's default.
public struct ViewState: Codable, Equatable, Sendable {
    public var page: Int?
    public var x: Double?
    public var y: Double?
    public var zoom: Double?
    /// a note shown as its reading view rather than its source
    public var reading: Bool?
    /// a web page's title, so its tab is named before it loads again
    public var title: String?

    public init(page: Int? = nil, x: Double? = nil, y: Double? = nil, zoom: Double? = nil, reading: Bool? = nil,
                title: String? = nil) {
        self.page = page
        self.x = x
        self.y = y
        self.zoom = zoom
        self.reading = reading
        self.title = title
    }
}

public struct Tab: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var path: String
    /// security-scoped bookmark, so the sandbox lets us reopen the file.
    public var bookmark: Data?
    public var view: ViewState

    public init(id: UUID = UUID(), path: String, bookmark: Data? = nil, view: ViewState = ViewState()) {
        self.id = id
        self.path = path
        self.bookmark = bookmark
        self.view = view
    }

    public static let historyPath = "carrel:history"
    public var isHistory: Bool { path == Self.historyPath }

    /// set when the tab is a web page: its path is then the address. file paths start with a slash.
    public var web: URL? {
        ["http://", "https://", "about:"].contains { path.lowercased().hasPrefix($0) } ? URL(string: path) : nil
    }
}

public struct Pane: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var tabs: [Tab]
    public var active: UUID?

    public init(id: UUID = UUID(), tabs: [Tab] = [], active: UUID? = nil) {
        self.id = id
        self.tabs = tabs
        self.active = active ?? tabs.first?.id
    }

    public var activeTab: Tab? { tabs.first { $0.id == active } }

    mutating func remove(_ tab: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tab }) else { return }
        tabs.remove(at: index)
        if active == tab { active = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id }
    }
}

/// row puts children side by side; column stacks them.
public enum Axis: String, Codable, Sendable { case row, column }

public struct Split: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var axis: Axis
    public var children: [Node]
    public var ratios: [Double]

    public init(id: UUID = UUID(), axis: Axis, children: [Node], ratios: [Double]? = nil) {
        self.id = id
        self.axis = axis
        self.children = children
        self.ratios = ratios ?? Split.even(children.count)
    }

    static func even(_ count: Int) -> [Double] { Array(repeating: 1 / Double(max(count, 1)), count: count) }
}

public indirect enum Node: Codable, Equatable, Sendable {
    case pane(Pane)
    case split(Split)

    private enum CodingKeys: String, CodingKey { case pane, split }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        if let pane = try box.decodeIfPresent(Pane.self, forKey: .pane) {
            self = .pane(pane)
        } else {
            self = .split(try box.decode(Split.self, forKey: .split))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pane(let pane): try box.encode(pane, forKey: .pane)
        case .split(let split): try box.encode(split, forKey: .split)
        }
    }

    public var panes: [Pane] {
        switch self {
        case .pane(let pane): [pane]
        case .split(let split): split.children.flatMap(\.panes)
        }
    }

    public var splitIDs: [UUID] {
        guard case .split(let split) = self else { return [] }
        return [split.id] + split.children.flatMap(\.splitIDs)
    }

    func mapPanes(_ transform: (Pane) -> Node?) -> Node? {
        switch self {
        case .pane(let pane):
            return transform(pane)
        case .split(var split):
            var children: [Node] = []
            var ratios: [Double] = []
            for (index, child) in split.children.enumerated() {
                guard let new = child.mapPanes(transform) else { continue }
                children.append(new)
                ratios.append(index < split.ratios.count ? split.ratios[index] : 0)
            }
            split.children = children
            split.ratios = ratios
            return children.isEmpty ? nil : .split(split)
        }
    }

    /// collapses single-child splits, merges same-axis nesting and repairs ratios.
    func normalized() -> Node {
        guard case .split(var split) = self else { return self }
        var ratios = split.ratios
        if ratios.count != split.children.count || ratios.contains(where: { !($0 > 0) }) {
            ratios = Split.even(split.children.count)
        }
        let total = ratios.reduce(0, +)
        var children: [Node] = []
        var merged: [Double] = []
        for (child, ratio) in zip(split.children, ratios) {
            let share = ratio / total
            let new = child.normalized()
            if case .split(let inner) = new, inner.axis == split.axis {
                children += inner.children
                merged += inner.ratios.map { $0 * share }
            } else {
                children.append(new)
                merged.append(share)
            }
        }
        if children.count == 1 { return children[0] }
        split.children = children
        split.ratios = merged
        return .split(split)
    }

    func mapSplits(_ transform: (inout Split) -> Void) -> Node {
        guard case .split(var split) = self else { return self }
        split.children = split.children.map { $0.mapSplits(transform) }
        transform(&split)
        return .split(split)
    }
}

public enum Edge: Sendable { case left, right, top, bottom }

public enum Preset: String, CaseIterable, Sendable {
    case one = "One Pane"
    case twoColumns = "Two Columns"
    case twoRows = "Two Rows"
    case threeColumns = "Three Columns"
    case threeRows = "Three Rows"
    case grid = "Two by Two"
    case onePlusTwo = "One Plus Two"
    case twoPlusOne = "Two Plus One"

    var paneCount: Int {
        switch self {
        case .one: 1
        case .twoColumns, .twoRows: 2
        case .threeColumns, .threeRows, .onePlusTwo, .twoPlusOne: 3
        case .grid: 4
        }
    }

    func tree(_ p: [Node]) -> Node {
        func row(_ children: [Node]) -> Node { .split(Split(axis: .row, children: children)) }
        func column(_ children: [Node]) -> Node { .split(Split(axis: .column, children: children)) }
        switch self {
        case .one: return p[0]
        case .twoColumns, .threeColumns: return row(p)
        case .twoRows, .threeRows: return column(p)
        case .grid: return column([row([p[0], p[1]]), row([p[2], p[3]])])
        case .onePlusTwo: return row([p[0], column([p[1], p[2]])])
        case .twoPlusOne: return row([column([p[0], p[1]]), p[2]])
        }
    }
}

/// the whole workspace arrangement: a tree of splits with tab groups at the leaves.
public struct Layout: Codable, Equatable, Sendable {
    // shortcut: fixed limit; make it a setting once memory is measured with more panes.
    public static let maxPanes = 4

    public var root: Node
    public var focused: UUID

    public init() {
        let pane = Pane()
        root = .pane(pane)
        focused = pane.id
    }

    public var panes: [Pane] { root.panes }
    public var focusedPane: Pane { pane(focused) ?? panes[0] }
    public var canSplit: Bool { panes.count < Self.maxPanes }

    public func pane(_ id: UUID) -> Pane? { panes.first { $0.id == id } }
    public func pane(containing tab: UUID) -> Pane? { panes.first { $0.tabs.contains { $0.id == tab } } }
    public func tab(_ id: UUID) -> Tab? { pane(containing: id)?.tabs.first { $0.id == id } }

    /// fixes what a hand-edited or damaged session could break.
    public mutating func repair() {
        root = root.normalized()
        for pane in panes where pane.activeTab == nil {
            update(pane.id) { $0.active = $0.tabs.first?.id }
        }
        if pane(focused) == nil { focused = panes.first?.id ?? focused }
    }

    public mutating func update(_ paneID: UUID, _ change: (inout Pane) -> Void) {
        root = root.mapPanes { pane in
            var pane = pane
            if pane.id == paneID { change(&pane) }
            return .pane(pane)
        } ?? root
    }

    public mutating func setView(_ view: ViewState, for tab: UUID) {
        guard let pane = pane(containing: tab) else { return }
        update(pane.id) { pane in
            if let index = pane.tabs.firstIndex(where: { $0.id == tab }) { pane.tabs[index].view = view }
        }
    }

    public mutating func relocate(_ tab: UUID, to path: String) {
        guard let pane = pane(containing: tab) else { return }
        update(pane.id) { pane in
            if let index = pane.tabs.firstIndex(where: { $0.id == tab }) { pane.tabs[index].path = path }
        }
    }

    public mutating func setBookmark(_ bookmark: Data, forPath path: String) {
        for pane in panes {
            update(pane.id) { pane in
                for index in pane.tabs.indices where pane.tabs[index].path == path {
                    pane.tabs[index].bookmark = bookmark
                }
            }
        }
    }

    /// the focused pane's next or previous tab, wrapping round.
    public mutating func cycleTab(by step: Int) {
        let pane = focusedPane
        guard let index = pane.tabs.firstIndex(where: { $0.id == pane.active }) else { return }
        activate(pane.tabs[Self.wrap(index + step, pane.tabs.count)].id)
    }

    public mutating func focusNextPane() {
        guard let index = panes.firstIndex(where: { $0.id == focused }) else { return }
        focused = panes[Self.wrap(index + 1, panes.count)].id
    }

    /// the keyboard's answer to dragging a tab onto another pane.
    public mutating func moveTabToNextPane() {
        guard panes.count > 1, let tab = focusedPane.active,
              let index = panes.firstIndex(where: { $0.id == focused }) else { return }
        move(tab, to: panes[Self.wrap(index + 1, panes.count)].id)
    }

    private static func wrap(_ index: Int, _ count: Int) -> Int { (index % count + count) % count }

    public mutating func activate(_ tab: UUID) {
        guard let pane = pane(containing: tab) else { return }
        update(pane.id) { $0.active = tab }
        focused = pane.id
    }

    /// adds to the pane, or just shows the tab if that file is already there.
    public mutating func open(_ tab: Tab, in paneID: UUID? = nil) {
        let target = pane(paneID ?? focused) ?? panes[0]
        if let existing = target.tabs.first(where: { $0.path == tab.path }) {
            activate(existing.id)
            return
        }
        update(target.id) {
            $0.tabs.append(tab)
            $0.active = tab.id
        }
        focused = target.id
    }

    /// shows a tab beside the one it came from: in another pane, or a new one.
    public mutating func open(_ tab: Tab, beside source: UUID) {
        let from = pane(containing: source)?.id ?? focused
        let others = panes.filter { $0.id != from }
        // a pane already on the web keeps the document beside it in view
        let target = others.first { $0.activeTab?.web != nil } ?? others.first { $0.tabs.isEmpty } ?? others.first
        if let target {
            open(tab, in: target.id)
        } else {
            split(from, edge: .right, with: tab)
        }
    }

    public mutating func close(_ tab: UUID) {
        guard let pane = pane(containing: tab) else { return }
        update(pane.id) { $0.remove(tab) }
        if self.pane(pane.id)?.tabs.isEmpty == true { removePane(pane.id) }
    }

    /// the last pane stays.
    public mutating func removePane(_ id: UUID) {
        guard panes.count > 1, let index = panes.firstIndex(where: { $0.id == id }) else { return }
        root = (root.mapPanes { $0.id == id ? nil : .pane($0) } ?? root).normalized()
        if focused == id { focused = panes[max(index - 1, 0)].id }
    }

    /// new pane beside `paneID`. returns nil at the pane limit.
    @discardableResult
    public mutating func split(_ paneID: UUID, edge: Edge, with tab: Tab? = nil) -> UUID? {
        guard canSplit, pane(paneID) != nil else { return nil }
        let new = Pane(tabs: tab.map { [$0] } ?? [])
        let axis: Axis = edge == .left || edge == .right ? .row : .column
        let before = edge == .left || edge == .top
        root = (root.mapPanes { pane in
            guard pane.id == paneID else { return .pane(pane) }
            let pair: [Node] = before ? [.pane(new), .pane(pane)] : [.pane(pane), .pane(new)]
            return .split(Split(axis: axis, children: pair))
        } ?? root).normalized()
        focused = new.id
        return new.id
    }

    /// drops a tab on a pane: its centre (edge nil) moves it, an edge splits there.
    public mutating func move(_ tabID: UUID, to paneID: UUID, edge: Edge? = nil) {
        guard let source = pane(containing: tabID), let tab = tab(tabID), pane(paneID) != nil else { return }
        if source.id == paneID && (edge == nil || source.tabs.count == 1) { return }
        let before = self
        close(tabID)
        if !place(tab, in: paneID, edge: edge) { self = before }
    }

    /// puts a tab that is in no pane into one, or into a new pane at its edge.
    /// false when that would pass the pane limit.
    mutating func place(_ tab: Tab, in paneID: UUID, edge: Edge?) -> Bool {
        if let edge { return split(paneID, edge: edge, with: tab) != nil }
        guard pane(paneID) != nil else { return false }
        update(paneID) {
            $0.tabs.append(tab)
            $0.active = tab.id
        }
        focused = paneID
        return true
    }

    /// keeps every tab: panes fill the new slots in order, extras merge into the first.
    public mutating func apply(_ preset: Preset) {
        var old = panes
        let count = preset.paneCount
        while old.count > count {
            let extra = old.remove(at: count)
            old[0].tabs += extra.tabs
            old[0].active = old[0].active ?? extra.active
        }
        while old.count < count { old.append(Pane()) }
        root = preset.tree(old.map(Node.pane))
        if pane(focused) == nil { focused = old[0].id }
    }

    public mutating func setRatios(_ ratios: [Double], for splitID: UUID) {
        root = root.mapSplits { split in
            if split.id == splitID && split.children.count == ratios.count { split.ratios = ratios }
        }
    }

    public mutating func evenOut(_ splitID: UUID) {
        root = root.mapSplits { split in
            if split.id == splitID { split.ratios = Split.even(split.children.count) }
        }
    }
}
