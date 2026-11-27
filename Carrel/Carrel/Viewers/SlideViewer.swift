// SPDX-License-Identifier: GPL-3.0-only
//
//  SlideViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelEngines
import CarrelServices
import Observation
import SwiftUI

/// a presentation one slide at a time, parsed off the main thread.
@Observable
final class SlideViewer: DocumentViewer {
    static let extensions: Set<String> = ["pptx", "pptm", "ppsx", "ppsm", "potx", "potm"]

    let url: URL
    private(set) var isLoading = true
    private(set) var problem: String?
    /// what was left out, ready to show.
    private(set) var missing: String?
    private(set) var current = 0
    var isFinding = false
    var query = ""
    private(set) var notFound = false

    @ObservationIgnored let scroll = NSScrollView()
    @ObservationIgnored let page = SlideView()
    @ObservationIgnored private(set) var canvas: SlideCanvas?
    @ObservationIgnored private let state: ViewState
    @ObservationIgnored private var task: Task<Pptx, Error>?

    var count: Int { canvas?.deck.slides.count ?? 0 }
    var notes: String { count > 0 ? canvas?.deck.slides[current].notes ?? "" : "" }

    init(url: URL, state: ViewState) {
        self.url = url
        self.state = state

        page.autoresizingMask = [.width, .height]
        page.margin = 16
        scroll.documentView = page
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 6
        scroll.magnification = state.zoom ?? 1
        page.step = { [weak self] in self?.select(($0 == .max ? self?.count ?? 0 : (self?.current ?? 0) + $0)) }

        let task = Task.detached(priority: .userInitiated) { try Pptx.read(url) }
        self.task = task
        Task { [weak self] in
            do {
                let deck = try await task.value
                self?.show(deck)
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

    private func show(_ deck: Pptx) {
        canvas = SlideCanvas(deck)
        page.canvas = canvas
        missing = leftOut(deck.missing)
        if deck.slides.isEmpty { problem = "This presentation has no slides." }
        select(state.page ?? 0)
        isLoading = false
    }

    func select(_ index: Int) {
        guard count > 0 else { return }
        current = min(max(index, 0), count - 1)
        page.index = current
    }

    var body: AnyView { AnyView(SlideDeckView(viewer: self)) }

    func capture() -> ViewState {
        // until it has loaded, the saved place is still the right one
        guard !isLoading, problem == nil else { return state }
        return ViewState(page: current == 0 ? nil : current,
                         zoom: scroll.magnification == 1 ? nil : scroll.magnification)
    }

    func zoom(_ zoom: Zoom) {
        let scale = switch zoom {
        case .in: scroll.magnification * 1.25
        case .out: scroll.magnification / 1.25
        case .actual, .fit: 1.0
        }
        let visible = scroll.contentView.bounds
        scroll.setMagnification(scale, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
    }

    func find() { isFinding = true }

    func reading(_ done: @escaping (Reading?) -> Void) {
        guard let slides = canvas?.deck.slides, slides.indices.contains(current) else { return done(nil) }
        done(Reading(text: slides[current].text))
    }

    /// to the next slide that says it. a new query starts at the slide in view.
    func search(backwards: Bool) {
        guard !query.isEmpty, count > 0, let slides = canvas?.deck.slides else { return }
        let first = page.highlight == query ? 1 : 0
        for step in first...count {
            let index = (current + (backwards ? -step : step) + count * 2) % count
            if slides[index].text.localizedStandardContains(query) {
                page.highlight = query
                select(index)
                notFound = false
                return
            }
        }
        notFound = true
    }

    func closeFind() {
        isFinding = false
        page.highlight = ""
    }
}

/// one slide scaled to fit, used for both the page and the thumbnails.
final class SlideView: NSView {
    var canvas: SlideCanvas? { didSet { needsDisplay = true } }
    var index = 0 { didSet { describe() } }
    var highlight = "" { didSet { needsDisplay = true } }
    var margin = 0.0
    /// moves by so many slides; `Int.max` means the last. nil for a thumbnail.
    var step: ((Int) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { step != nil }

    private var slide: Pptx.Slide? {
        guard let slides = canvas?.deck.slides, slides.indices.contains(index) else { return nil }
        return slides[index]
    }

    private func describe() {
        needsDisplay = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Slide \(index + 1). \(slide?.text ?? "")")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let slide, let context = NSGraphicsContext.current?.cgContext else { return }
        let size = canvas.size
        let scale = min((bounds.width - margin * 2) / size.width, (bounds.height - margin * 2) / size.height)
        guard scale > 0 else { return }
        context.saveGState()
        context.translateBy(x: (bounds.width - size.width * scale) / 2, y: (bounds.height - size.height * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        canvas.draw(slide, in: context, highlight: highlight)
        context.restoreGState()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
    }

    // thumbnails leave clicks to the button around them
    override func hitTest(_ point: NSPoint) -> NSView? { step == nil ? nil : super.hitTest(point) }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow, .upArrow, .pageUp: step?(-1)
        case .rightArrow, .downArrow, .pageDown: step?(1)
        case .home: step?(-1_000_000)
        case .end: step?(.max)
        default:
            if event.characters == " " { step?(1) } else { super.keyDown(with: event) }
        }
    }

    /// the edit menu's copy takes the slide's words.
    @objc func copy(_ sender: Any?) {
        guard let text = slide?.text, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard step != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy Slide Text", action: #selector(copy(_:)), keyEquivalent: "").target = self
        return menu
    }
}

private struct Thumbnail: NSViewRepresentable {
    let canvas: SlideCanvas
    let index: Int

    func makeNSView(context: Context) -> SlideView { SlideView() }

    func updateNSView(_ view: SlideView, context: Context) {
        view.canvas = canvas
        view.index = index
        view.setAccessibilityElement(false)
    }
}

private struct SlideDeckView: View {
    @Bindable var viewer: SlideViewer

    var body: some View {
        VStack(spacing: 0) {
            if viewer.isFinding {
                FindBar(query: $viewer.query, notFound: viewer.notFound,
                        search: { viewer.search(backwards: $0) }, close: { viewer.closeFind() })
            }
            if let missing = viewer.missing {
                LeftOutBanner(text: missing, url: viewer.url)
            }
            if let problem = viewer.problem {
                LoadProblem(message: problem, url: viewer.url)
            // isLoading is read first, as the canvas itself is not observed
            } else if !viewer.isLoading, let canvas = viewer.canvas {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        // a narrow pane gives the slide all its room
                        if proxy.size.width > 480 {
                            rail(canvas)
                            Divider()
                        }
                        VStack(spacing: 0) {
                            Hosted(view: viewer.scroll)
                            if !viewer.notes.isEmpty { notes }
                            bar
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func rail(_ canvas: SlideCanvas) -> some View {
        let height = 112 * canvas.size.height / canvas.size.width
        return ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(0..<viewer.count, id: \.self) { index in
                        Button { viewer.select(index) } label: {
                            HStack(spacing: 4) {
                                Text("\(index + 1)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, alignment: .trailing)
                                Thumbnail(canvas: canvas, index: index)
                                    .frame(width: 112, height: min(max(height, 40), 200))
                                    .border(index == viewer.current ? Color.accentColor : Color.primary.opacity(0.15),
                                            width: index == viewer.current ? 2 : 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityLabel("Slide \(index + 1)")
                        .accessibilityAddTraits(index == viewer.current ? .isSelected : [])
                    }
                }
                .padding(8)
            }
            .frame(width: 156)
            .onAppear { scroller.scrollTo(viewer.current, anchor: .center) }
            .onChange(of: viewer.current) { scroller.scrollTo(viewer.current) }
        }
    }

    private var notes: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView {
                Text(viewer.notes)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 90)
            .accessibilityLabel("Speaker Notes")
        }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Button { viewer.select(viewer.current - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(viewer.current == 0)
                    .accessibilityLabel("Previous Slide")
                Text("\(viewer.current + 1) of \(viewer.count)").monospacedDigit()
                Button { viewer.select(viewer.current + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(viewer.current >= viewer.count - 1)
                    .accessibilityLabel("Next Slide")
            }
            .buttonStyle(.borderless)
            .padding(4)
        }
    }
}
