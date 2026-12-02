// SPDX-License-Identifier: GPL-3.0-only
//
//  PDFViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import Combine
import PDFKit
import SwiftUI

@Observable
final class PDFViewer: DocumentViewer, LinkSource {
    fileprivate struct Entry: Identifiable {
        let id = UUID()
        let outline: PDFOutline
        var children: [Entry]?
    }

    @ObservationIgnored let view: AnnotatingPDFView
    var onLink: (URL) -> Void {
        get { view.onLink }
        set { view.onLink = newValue }
    }
    @ObservationIgnored let file: PDFFile
    @ObservationIgnored private var document: PDFDocument { file.document }
    /// the saved place, until the view has a size and can go there.
    @ObservationIgnored private var pending: ViewState?
    @ObservationIgnored private let settle = Settle()
    @ObservationIgnored private var observers: Set<AnyCancellable> = []
    @ObservationIgnored fileprivate lazy var outline = Self.entries(document.outlineRoot) ?? []

    private static let toolKey = "lastAnnotationTool", shadeKey = "lastHighlightColor"

    fileprivate var tool: Tool? {
        didSet {
            view.tool = tool
            UserDefaults.standard.set(tool?.rawValue, forKey: Self.toolKey)
        }
    }
    fileprivate var shade: NoteColor {
        didSet {
            view.shade = shade
            UserDefaults.standard.set(shade.rawValue, forKey: Self.shadeKey)
        }
    }
    /// writes the marks into a new note.
    var onExport: (String, [Revision.Excerpt]) -> Void = { _, _ in }
    fileprivate var showContents = false
    fileprivate var showFind = false
    fileprivate var query = ""
    fileprivate var matches: [PDFSelection] = []
    fileprivate var current = 0
    fileprivate var findRequests = 0

    init(file: PDFFile, state: ViewState) {
        self.file = file
        view = AnnotatingPDFView(file: file)
        pending = state
        let defaults = UserDefaults.standard
        shade = defaults.string(forKey: Self.shadeKey).flatMap(NoteColor.init) ?? .yellow
        view.shade = shade
        view.autoScales = true
        view.onTool = { [weak self] in self?.tool = $0 }
        let document = file.document

        let center = NotificationCenter.default
        center.publisher(for: .PDFDocumentDidFindMatch, object: document)
            .sink { [weak self] note in
                guard let match = note.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection else { return }
                MainActor.assumeIsolated { self?.found(match) }
            }
            .store(in: &observers)
        center.publisher(for: .PDFDocumentDidEndFind, object: document)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.highlight() } }
            .store(in: &observers)
        // the toolbar comes back as it was left
        if file.canAnnotate { tool = defaults.string(forKey: Self.toolKey).flatMap(Tool.init) }
    }

    func export() {
        let excerpts = view.excerpts()
        guard !excerpts.isEmpty else { return NSSound.beep() }
        onExport(file.url.deletingPathExtension().lastPathComponent, excerpts)
    }

    var body: AnyView { AnyView(PDFReader(viewer: self)) }

    fileprivate func restoreWhenSettled() {
        if pending != nil { settle { [weak self] in self?.restore() } }
    }

    private func restore() {
        guard let state = pending, view.bounds.width > 0 else { return }
        if let zoom = state.zoom {
            view.autoScales = false
            view.scaleFactor = zoom
        }
        if let index = state.page, let page = document.page(at: index) {
            if let x = state.x, let y = state.y {
                view.go(to: PDFDestination(page: page, at: CGPoint(x: x, y: y)))
            } else {
                view.go(to: page)
            }
        }
        pending = nil
    }

    func capture() -> ViewState {
        if let pending { return pending }
        var state = ViewState(zoom: view.autoScales ? nil : view.scaleFactor)
        if let destination = view.currentDestination, let page = destination.page {
            state.page = document.index(for: page)
            state.x = destination.point.x
            state.y = destination.point.y
        }
        return state
    }

    func zoom(_ zoom: Zoom) {
        switch zoom {
        case .in: view.zoomIn(nil)
        case .out: view.zoomOut(nil)
        case .actual: view.scaleFactor = 1
        case .fit: view.autoScales = true
        }
    }

    func reading(_ done: @escaping (Reading?) -> Void) {
        var runs: [(page: PDFPage, range: NSRange)] = []
        if let selection = view.currentSelection, selection.string?.isEmpty == false {
            for page in selection.pages {
                for index in 0..<selection.numberOfTextRanges(on: page) {
                    runs.append((page, selection.range(at: index, on: page)))
                }
            }
        } else if let page = view.currentPage {
            runs = [(page, NSRange(location: 0, length: page.numberOfCharacters))]
        }
        var text = ""
        // where each run starts in the text being read
        var starts: [Int] = []
        for run in runs {
            guard let string = run.page.string as NSString?, NSMaxRange(run.range) <= string.length else { continue }
            if !text.isEmpty { text += "\n" }
            starts.append((text as NSString).length)
            text += string.substring(with: run.range)
        }
        guard !text.isEmpty, starts.count == runs.count else { return done(nil) }
        // the words are marked on the page, so the selection has done its job
        view.clearSelection()

        done(Reading(text: text) { [weak self] range in
            guard let self else { return }
            guard let range, let index = starts.lastIndex(where: { $0 <= range.location }),
                  let word = runs[index].page.selection(for: NSRange(
                      location: runs[index].range.location + range.location - starts[index],
                      length: range.length)) else { return highlight() }
            word.color = .systemOrange
            view.highlightedSelections = [word]
            let page = runs[index].page
            if !view.bounds.intersects(view.convert(word.bounds(for: page), from: page)) { view.go(to: word) }
        })
    }

    func find() {
        showFind = true
        findRequests += 1
    }

    fileprivate func search() {
        document.cancelFindString()
        matches = []
        current = 0
        view.highlightedSelections = nil
        view.clearSelection()
        if !query.isEmpty { document.beginFindString(query, withOptions: .caseInsensitive) }
    }

    private func found(_ match: PDFSelection) {
        // another pane on the same document may be the one searching
        guard !query.isEmpty, match.string?.localizedCaseInsensitiveContains(query) == true else { return }
        match.color = .systemYellow
        matches.append(match)
        if matches.count == 1 { reveal(0) }
        // shortcut: stop a one-letter search in a textbook from filling memory
        if matches.count == 1000 {
            document.cancelFindString()
            highlight()
        }
    }

    private func highlight() {
        view.highlightedSelections = matches.isEmpty ? nil : matches
    }

    fileprivate func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        reveal((current + delta + matches.count) % matches.count)
    }

    private func reveal(_ index: Int) {
        current = index
        view.setCurrentSelection(matches[index], animate: true)
        view.scrollSelectionToVisible(nil)
    }

    fileprivate func closeFind() {
        showFind = false
        query = ""
        search()
    }

    fileprivate func go(to outline: PDFOutline) {
        if let destination = outline.destination {
            view.go(to: destination)
        } else if let action = outline.action as? PDFActionGoTo {
            view.go(to: action.destination)
        }
    }

    private static func entries(_ outline: PDFOutline?, depth: Int = 0) -> [Entry]? {
        // depth cap: a hostile outline can loop
        guard let outline, outline.numberOfChildren > 0, depth < 16 else { return nil }
        return (0..<outline.numberOfChildren).compactMap { outline.child(at: $0) }
            .map { Entry(outline: $0, children: entries($0, depth: depth + 1)) }
    }
}

private struct PDFReader: View {
    @Bindable var viewer: PDFViewer
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle(isOn: $viewer.showContents) { Image(systemName: "list.bullet") }
                    .toggleStyle(.button)
                    .help("Contents")
                    .accessibilityLabel("Contents")
                Divider().frame(height: 14)
                Group {
                    tool("highlighter", "Highlight", .highlight)
                    Menu {
                        ForEach(NoteColor.allCases, id: \.self) { option in
                            Button { viewer.shade = option } label: {
                                Label(option.rawValue, systemImage: viewer.shade == option ? "checkmark.circle.fill" : "circle.fill")
                                    .foregroundStyle(Color(nsColor: option.color))
                            }
                        }
                    } label: {
                        Circle().fill(Color(nsColor: viewer.shade.color)).frame(width: 10, height: 10)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Highlight Color")
                    .accessibilityLabel("Highlight Color")
                    button("underline", "Underline") { viewer.view.mark(.underline) }
                    button("strikethrough", "Strikethrough") { viewer.view.mark(.strikethrough) }
                    tool("note.text", "Add Note", .note)
                    tool("pencil.tip", "Draw", .pen)
                }
                .disabled(!viewer.file.canAnnotate)
                button("square.and.arrow.up", "Export Highlights and Notes to a Note") { viewer.export() }
                Spacer()
                if viewer.showFind {
                    TextField("Find in document", text: $viewer.query)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                        .focused($searching)
                        .onSubmit { viewer.step(1) }
                        .onExitCommand { viewer.closeFind() }
                    Text(viewer.matches.isEmpty ? "0" : "\(viewer.current + 1) of \(viewer.matches.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button { viewer.step(-1) } label: { Image(systemName: "chevron.up") }
                        .accessibilityLabel("Previous match")
                    Button { viewer.step(1) } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel("Next match")
                    Button("Done") { viewer.closeFind() }
                } else {
                    Button { viewer.find() } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("Find")
                }
            }
            .controlSize(.small)
            .padding(4)
            Divider()
            HStack(spacing: 0) {
                if viewer.showContents {
                    Group {
                        // slides and exports often carry no outline; pages still help
                        if viewer.outline.isEmpty {
                            Thumbnails(view: viewer.view)
                        } else {
                            List(viewer.outline, children: \.children) { entry in
                                Button(entry.outline.label ?? "Untitled") { viewer.go(to: entry.outline) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(width: 200)
                    Divider()
                }
                Hosted(view: viewer.view)
                    .background(GeometryReader { proxy in
                        Color.clear
                            .onAppear { viewer.restoreWhenSettled() }
                            .onChange(of: proxy.size) { viewer.restoreWhenSettled() }
                    })
            }
        }
        .onChange(of: viewer.query) { viewer.search() }
        .onChange(of: viewer.findRequests) { searching = true }
        .onAppear { if viewer.showFind { searching = true } }
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .help(title)
            .accessibilityLabel(title)
    }

    private func tool(_ symbol: String, _ title: String, _ tool: Tool) -> some View {
        Toggle(isOn: Binding(get: { viewer.tool == tool }, set: { viewer.tool = $0 ? tool : nil })) {
            Image(systemName: symbol)
        }
        .toggleStyle(.button)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct Thumbnails: NSViewRepresentable {
    let view: PDFView

    func makeNSView(context: Context) -> PDFThumbnailView {
        let thumbnails = PDFThumbnailView()
        thumbnails.pdfView = view
        thumbnails.thumbnailSize = CGSize(width: 120, height: 150)
        thumbnails.unregisterAllDraggedTypes()
        return thumbnails
    }

    func updateNSView(_ thumbnails: PDFThumbnailView, context: Context) {}
}
