// SPDX-License-Identifier: GPL-3.0-only
//
//  NoteViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import Observation
import SwiftUI
import WebKit

/// a markdown or plain text editor, with a reading view for markdown.
@Observable
final class NoteViewer: NSObject, DocumentViewer, LinkSource, NSTextViewDelegate {
    @ObservationIgnored let file: NoteFile
    @ObservationIgnored let isMarkdown: Bool
    private(set) var isReading = false

    @ObservationIgnored let textView: EditorTextView
    @ObservationIgnored let scroll = NSScrollView()
    @ObservationIgnored private let layoutManager = NSLayoutManager()
    @ObservationIgnored var onLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored private(set) lazy var reader = {
        let reader = ReadingView()
        // read late: the workspace sets it after the note has rendered
        reader.onLink = { [weak self] in self?.onLink($0) }
        return reader
    }()
    @ObservationIgnored private var pending: ViewState?
    @ObservationIgnored private let settle = Settle()
    @ObservationIgnored private let rerender = Settle()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(file: NoteFile, state: ViewState, model: AppModel) {
        self.file = file
        isMarkdown = file.url.pathExtension.lowercased() != "txt"
        pending = state

        file.storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        textView = EditorTextView(frame: .zero, textContainer: container)
        super.init()

        textView.delegate = self
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // curly quotes and long dashes would change what markdown means
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isEditable = FileManager.default.isWritableFile(atPath: file.url.path)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        if let zoom = state.zoom { file.zoom(to: zoom) }
        textView.typingAttributes = file.attributes
        textView.setAccessibilityLabel("Note text")
        textView.addImage = { [weak model, weak file] data, ext in
            guard let model, let file else { return nil }
            return model.addImage(data, ext: ext, to: file)
        }
        textView.onWindow = { [weak self] in self?.focusIfNew() }

        scroll.documentView = textView
        scroll.hasVerticalScroller = true

        observers = [
            NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification,
                                                   object: file.storage, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.textChanged() }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                   object: nil, queue: nil) { [weak file] _ in
                MainActor.assumeIsolated { file?.reload() }
            },
        ]
        // markdown opens formatted, unless there is nothing yet to read or it was left in the source
        if isMarkdown && (state.reading ?? (!file.wantsFocus && file.storage.length > 0)) {
            isReading = true
            render(scrollingTo: state.y)
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func undoManager(for view: NSTextView) -> UndoManager? { file.undo }

    var body: AnyView { AnyView(NoteView(viewer: self)) }

    /// the text is shared between panes, so each editor lets go of it when it leaves.
    fileprivate func appear() {
        if layoutManager.textStorage == nil { file.storage.addLayoutManager(layoutManager) }
        file.reload()
        settle { [weak self] in self?.restore() }
    }

    fileprivate func disappear() {
        file.flush()
        file.storage.removeLayoutManager(layoutManager)
    }

    private func focusIfNew() {
        guard file.wantsFocus else { return }
        file.wantsFocus = false
        DispatchQueue.main.async { self.textView.window?.makeFirstResponder(self.textView) }
    }

    private func restore() {
        guard let state = pending, scroll.frame.height > 0 || isReading else { return }
        if !isReading, let y = state.y, let container = textView.textContainer {
            // text is laid out lazily; lay it out before jumping into it
            layoutManager.ensureLayout(for: container)
            textView.scroll(NSPoint(x: 0, y: y))
        }
        pending = nil
    }

    func capture() -> ViewState {
        if let pending { return pending }
        if isReading { reader.refreshScroll() }
        let zoom = isReading ? reader.view.pageZoom : file.fontScale
        return ViewState(y: isReading ? reader.scrollY : scroll.contentView.bounds.origin.y,
                         zoom: zoom == 1 ? nil : zoom, reading: isReading)
    }

    func zoom(_ zoom: Zoom) {
        var scale = isReading ? reader.view.pageZoom : file.fontScale
        switch zoom {
        case .in: scale = min(scale * 1.15, 4)
        case .out: scale = max(scale / 1.15, 0.5)
        case .actual, .fit: scale = 1
        }
        if isReading {
            reader.view.pageZoom = scale
        } else {
            file.zoom(to: scale)
            textView.typingAttributes = file.attributes
        }
    }

    // MARK: - reading

    func toggleReading() {
        guard isMarkdown else { return }
        pending = nil
        isReading.toggle()
        if isReading {
            file.flush()
            render()
        } else {
            DispatchQueue.main.async { self.textView.window?.makeFirstResponder(self.textView) }
        }
    }

    private func render(scrollingTo y: Double? = nil) {
        reader.show(file.storage.string, from: file.url.deletingLastPathComponent(), scrollingTo: y)
    }

    /// another pane may be typing into the note this one is showing.
    private func textChanged() {
        guard isReading else { return }
        rerender(after: 0.5) { [weak self] in
            self?.reader.refreshScroll()
            self?.render()
        }
    }

    func reading(_ done: @escaping (Reading?) -> Void) {
        if isReading { reader.reading(done) } else { done(textView.reading) }
    }

    // MARK: - editing

    func find() { show(.showFindInterface) }
    func replace() { show(.showReplaceInterface) }

    private func show(_ action: NSTextFinder.Action) {
        // finding happens in the source
        if isReading { toggleReading() }
        let item = NSMenuItem()
        item.tag = action.rawValue
        DispatchQueue.main.async {
            self.textView.window?.makeFirstResponder(self.textView)
            self.textView.performTextFinderAction(item)
        }
    }

    func wrap(_ marker: String) {
        guard !isReading else { return }
        textView.apply(MarkdownEdit.wrap(textView.string, textView.selectedRange(), marker))
    }

    func prefix(_ prefix: MarkdownEdit.Prefix) {
        guard !isReading else { return }
        textView.apply(MarkdownEdit.prefix(textView.string, textView.selectedRange(), prefix))
    }

    func link() {
        guard !isReading else { return }
        textView.apply(MarkdownEdit.link(textView.string, textView.selectedRange()))
    }
}

private struct NoteView: View {
    let viewer: NoteViewer

    var body: some View {
        VStack(spacing: 0) {
            if viewer.isMarkdown {
                toolbar
                Divider()
            }
            if let problem = viewer.file.problem {
                banner(problem)
                Divider()
            }
            if viewer.isReading {
                Hosted(view: viewer.reader.view)
            } else {
                Hosted(view: viewer.scroll)
            }
        }
        .onAppear { viewer.appear() }
        .onDisappear { viewer.disappear() }
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            Group {
                button("Heading", "number") { viewer.prefix(.heading) }
                button("Bold", "bold") { viewer.wrap("**") }
                button("Italic", "italic") { viewer.wrap("*") }
                button("Strikethrough", "strikethrough") { viewer.wrap("~~") }
                button("Code", "chevron.left.forwardslash.chevron.right") { viewer.wrap("`") }
                button("Link", "link") { viewer.link() }
                button("Bulleted List", "list.bullet") { viewer.prefix(.bullet) }
                button("Numbered List", "list.number") { viewer.prefix(.number) }
                button("Task List", "checklist") { viewer.prefix(.task) }
                button("Quote", "text.quote") { viewer.prefix(.quote) }
            }
            .disabled(viewer.isReading)
            Spacer()
            button(viewer.isReading ? "Edit" : "Reading View",
                   viewer.isReading ? "pencil" : "book") { viewer.toggleReading() }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 6)
        .frame(height: 28)
        // narrow panes clip the end rather than squash the buttons
        .clipped()
    }

    private func button(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .help(name)
        .accessibilityLabel(name)
    }

    private func banner(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(problem) Your text is kept as a draft.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(viewer.file.conflicted ? "Keep Mine" : "Try Again") { viewer.file.keepMine() }
                if viewer.file.conflicted {
                    Button("Use the File's") { viewer.file.useFile() }
                }
            }
        }
        .font(.callout)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.2))
    }
}
