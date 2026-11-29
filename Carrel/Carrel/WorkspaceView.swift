// SPDX-License-Identifier: GPL-3.0-only
//
//  WorkspaceView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import SwiftUI

/// the sidebar beside the workspace.
struct MainView: View {
    let model: AppModel
    let window: UUID

    @Environment(\.openWindow) private var openWindow
    /// swiftui builds a window it never shows when finder opens a file; that one stays inert.
    @State private var shown = false

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 160, ideal: 220, max: 400)
        } detail: {
            WorkspaceView(model: model, window: window) {
                shown = true
                model.openScene = { openWindow(id: "main", value: $0) }
                model.restoreWindows()
            }
                .frame(minWidth: 640, minHeight: 420)
                .safeAreaInset(edge: .bottom, spacing: 0) { SpeechBar(speaker: model.speaker) }
        }
        .modifier(Tips(model: model, window: window, shown: shown))
        .sheet(isPresented: Binding(get: { shown && model.switching == window },
                                    set: { if !$0 { model.switching = nil } })) {
            QuickSwitcher(model: model)
        }
    }
}

/// draws the layout tree as nested `NSSplitView`s.
struct WorkspaceView: NSViewControllerRepresentable {
    let model: AppModel
    let window: UUID
    let onShow: () -> Void

    func makeNSViewController(context: Context) -> SplitTreeController {
        SplitTreeController(model: model, window: window, onShow: onShow)
    }

    func updateNSViewController(_ controller: SplitTreeController, context: Context) {
        controller.show(model.layout(of: window).root)
    }
}

final class SplitTreeController: NSViewController {
    private let model: AppModel
    private let window: UUID
    private let onShow: () -> Void
    private var appeared = false
    private var observer: NSObjectProtocol?
    /// pane views outlive rebuilds, so documents stay loaded when the tree changes.
    private var panes: [UUID: NSView] = [:]
    private var splits: [UUID: RatioSplitView] = [:]
    private var shape = ""
    private var monitor: Any?

    init(model: AppModel, window: UUID, onShow: @escaping () -> Void) {
        self.model = model
        self.window = window
        self.onShow = onShow
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        view = NSView()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !appeared, let screen = view.window {
            appeared = true
            model.attach(screen, as: window)
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: screen, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { self.model.activate(self.window) }
                }
            }
            show(model.layout(of: window).root)
            // outside this layout pass, as it changes swiftui state
            DispatchQueue.main.async(execute: onShow)
        }
        // closing goes through the model, so unsaved changes are never left without a window
        let close = view.window?.standardWindowButton(.closeButton)
        close?.target = self
        close?.action = #selector(closeWindow)
        // appkit document views swallow clicks, so watch for them here to track focus
        monitor = monitor ?? NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            if let self, event.window == self.view.window {
                for (id, pane) in self.panes
                where pane.bounds.contains(pane.convert(event.locationInWindow, from: nil)) {
                    self.model.focus(id)
                }
            }
            return event
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        // a hidden window comes back; a closed one has left the session
        guard model.windows[window] == nil else { return }
        observer.map(NotificationCenter.default.removeObserver)
        monitor.map(NSEvent.removeMonitor)
        (observer, monitor) = (nil, nil)
    }

    @objc private func closeWindow() {
        model.close(window: window)
    }

    func show(_ root: Node) {
        // nothing is built for a window nobody sees, so it never claims a viewer
        guard appeared else { return }
        let next = Self.shape(of: root)
        if next == shape {
            apply(root)
            return
        }
        shape = next
        view.subviews.forEach { $0.removeFromSuperview() }
        splits = [:]
        let ids = Set(root.panes.map(\.id))
        panes = panes.filter { ids.contains($0.key) }

        let content = build(root)
        content.frame = view.bounds
        content.autoresizingMask = [.width, .height]
        view.addSubview(content)
    }

    private static func shape(of node: Node) -> String {
        switch node {
        case .pane(let pane): pane.id.uuidString
        case .split(let split):
            "\(split.id)\(split.axis)(\(split.children.map { Self.shape(of: $0) }.joined(separator: ",")))"
        }
    }

    private func build(_ node: Node) -> NSView {
        switch node {
        case .pane(let pane):
            if let existing = panes[pane.id] {
                existing.removeFromSuperview()
                return existing
            }
            let host = NSHostingView(rootView: PaneView(model: model, paneID: pane.id))
            host.sizingOptions = []
            panes[pane.id] = host
            return host
        case .split(let split):
            let view = RatioSplitView()
            view.isVertical = split.axis == .row
            view.dividerStyle = .thin
            view.ratios = split.ratios
            view.onResize = { [weak self] in self?.model.setRatios($0, for: split.id) }
            view.onEvenOut = { [weak self] in self?.model.change { $0.evenOut(split.id) } }
            for child in split.children { view.addArrangedSubview(build(child)) }
            splits[split.id] = view
            return view
        }
    }

    /// same tree, new ratios.
    private func apply(_ node: Node) {
        guard case .split(let split) = node else { return }
        if let view = splits[split.id], zip(view.ratios, split.ratios).contains(where: { abs($0 - $1) > 0.002 }) {
            view.ratios = split.ratios
            view.applyRatios()
        }
        split.children.forEach(apply)
    }
}

final class RatioSplitView: NSSplitView, NSSplitViewDelegate {
    private static let minimum: CGFloat = 160

    var ratios: [Double] = []
    var onResize: ([Double]) -> Void = { _ in }
    var onEvenOut: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // appkit asks the delegate about this one, and we are the delegate: it would recurse forever
    override func responds(to selector: Selector!) -> Bool {
        selector != #selector(NSSplitViewController.toggleSidebar(_:)) && super.responds(to: selector)
    }

    override func layout() {
        super.layout()
        applyRatios()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        applyRatios()
    }

    /// sizes panes from the model, so window resizes stay proportional. frames are set directly
    /// because `setPosition` clamps against subviews that have no size yet.
    func applyRatios() {
        guard ratios.count == arrangedSubviews.count else { return }
        let length = isVertical ? bounds.width : bounds.height
        let space = length - dividerThickness * CGFloat(ratios.count - 1)
        // not sized yet: let appkit keep the frames consistent
        guard space > 0, bounds.width > 0, bounds.height > 0 else { return adjustSubviews() }
        var position: CGFloat = 0
        for (view, ratio) in zip(arrangedSubviews, ratios) {
            let size = space * ratio
            view.frame = isVertical
                ? NSRect(x: position, y: 0, width: size, height: bounds.height)
                : NSRect(x: 0, y: position, width: bounds.width, height: size)
            position += size + dividerThickness
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        // only dividers reach this view; clicks on panes land in the panes
        if event.clickCount == 2 {
            onEvenOut()
        } else {
            super.mouseDown(with: event)
        }
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        // user drags carry the divider index; layout passes do not
        guard notification.userInfo?["NSSplitViewDividerIndex"] != nil else { return }
        let sizes = arrangedSubviews.map { Double(isVertical ? $0.frame.width : $0.frame.height) }
        let total = sizes.reduce(0, +)
        guard total > 0 else { return }
        ratios = sizes.map { $0 / total }
        onResize(ratios)
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat,
                   ofSubviewAt index: Int) -> CGFloat {
        let frame = arrangedSubviews[index].frame
        return max(proposed, (isVertical ? frame.minX : frame.minY) + Self.minimum)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat,
                   ofSubviewAt index: Int) -> CGFloat {
        let frame = arrangedSubviews[index + 1].frame
        return min(proposed, (isVertical ? frame.maxX : frame.maxY) - Self.minimum)
    }
}
