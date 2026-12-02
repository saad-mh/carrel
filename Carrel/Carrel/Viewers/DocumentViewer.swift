// SPDX-License-Identifier: GPL-3.0-only
//
//  DocumentViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import SwiftUI
import UniformTypeIdentifiers

enum Zoom { case `in`, out, actual, fit }

/// a viewer whose document holds links to the web.
protocol LinkSource: AnyObject {
    var onLink: (URL) -> Void { get set }
}

/// web links go where the viewer says and mail to the mail app. a document may not open anything else.
func follow(_ link: URL, web: (URL) -> Void) {
    switch link.scheme?.lowercased() {
    case "http", "https": web(link)
    case "mailto": NSWorkspace.shared.open(link)
    default: break
    }
}

/// what every document type offers the workspace.
protocol DocumentViewer: AnyObject {
    var body: AnyView { get }
    /// where the user is now.
    func capture() -> ViewState
    func zoom(_ zoom: Zoom)
    func find()
    /// the selection, or else the page in view. nil when there are no words to read.
    func reading(_ done: @escaping (Reading?) -> Void)
}

extension DocumentViewer {
    func reading(_ done: @escaping (Reading?) -> Void) { done(nil) }
}

extension NSTextView {
    /// the selection, or else all of the text, marked as it is read.
    var reading: Reading {
        let all = string as NSString
        let selected = selectedRange()
        let part = selected.length > 0 ? selected : NSRange(location: 0, length: all.length)
        return Reading(text: all.substring(with: part)) { [weak self] range in
            guard let self, let layout = layoutManager else { return }
            let length = (string as NSString).length
            layout.removeTemporaryAttribute(.backgroundColor,
                                            forCharacterRange: NSRange(location: 0, length: length))
            guard let range else { return }
            let word = NSRange(location: part.location + range.location, length: range.length)
            // the text may have been edited since reading began
            guard NSMaxRange(word) <= length else { return }
            layout.addTemporaryAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.5),
                                         forCharacterRange: word)
            scrollRangeToVisible(word)
        }
    }
}

/// runs the work once resizing stops. restoring a place into a pane still being sized lands elsewhere.
final class Settle {
    private var next: DispatchWorkItem?

    func callAsFunction(after delay: Double = 0.2, _ work: @escaping () -> Void) {
        next?.cancel()
        let item = DispatchWorkItem(block: work)
        next = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

struct ViewerHost: View {
    let model: AppModel
    let tab: CarrelServices.Tab

    @State private var viewer: DocumentViewer?

    var body: some View {
        Group {
            if let viewer { viewer.body } else { Color.clear }
        }
        .onAppear {
            let current = viewer ?? (tab.isHistory
                ? HistoryViewer(tab: tab.id, model: model)
                : tab.web != nil
                ? WebViewer(tab: tab, model: model)
                : Self.make(model.url(for: tab), state: tab.view, model: model))
            (current as? LinkSource)?.onLink = { [model, id = tab.id] in model.openLink($0, from: id) }
            viewer = current
            model.live[tab.id] = current
        }
        .onDisappear {
            // the tab may already have a newer viewer in another pane
            if let viewer, model.live[tab.id] === viewer { model.live[tab.id] = nil }
            if let history = (viewer as? WebViewer)?.history, model.windows.tab(tab.id) != nil {
                model.history[tab.id] = history
            }
        }
    }

    private static func make(_ url: URL, state: ViewState, model: AppModel) -> DocumentViewer {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return Notice("This file can't be read. It may have been moved or deleted.", url: nil, state: state)
        }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        if type.conforms(to: .pdf) {
            return model.pdf(url).map { file in
                let viewer = PDFViewer(file: file, state: state)
                viewer.onExport = { [weak model] in model?.exportMarks(title: $0, $1) }
                return viewer
            } ?? Notice("This PDF could not be opened.", url: url, state: state)
        }
        if type.conforms(to: .image) {
            return ImageViewer(url: url, state: state)
                ?? Notice("This image could not be opened.", url: url, state: state)
        }
        if ["docx", "docm", "dotx", "dotm"].contains(url.pathExtension.lowercased()) {
            return DocxViewer(url: url, state: state)
        }
        if SheetViewer.extensions.contains(url.pathExtension.lowercased()) {
            return SheetViewer(url: url, state: state)
        }
        if SlideViewer.extensions.contains(url.pathExtension.lowercased()) {
            return SlideViewer(url: url, state: state)
        }
        do {
            // markdown and plain text are edited; other text is only read
            if ["md", "markdown", "mdown", "txt"].contains(url.pathExtension.lowercased()) {
                return NoteViewer(file: try model.note(url), state: state, model: model)
            }
            return TextViewer(text: try TextFile.read(url), state: state)
        } catch TextFile.Failure.notText {
            return Notice("Carrel can't show this kind of file yet.", url: url, state: state)
        } catch {
            return Notice(error.localizedDescription, url: url, state: state)
        }
    }
}

/// shown instead of a document. keeps the saved place for when the file works again.
private final class Notice: DocumentViewer {
    private let message: String
    private let url: URL?
    private let state: ViewState

    init(_ message: String, url: URL?, state: ViewState) {
        self.message = message
        self.url = url
        self.state = state
    }

    var body: AnyView {
        AnyView(VStack(spacing: 12) {
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let url { OpenExternallyButton(url: url) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity))
    }

    func capture() -> ViewState { state }
    func zoom(_ zoom: Zoom) {}
    func find() {}
}

/// hidden when there is no other app, so a file never bounces back to carrel.
struct OpenExternallyButton: View {
    let url: URL

    var body: some View {
        if let app = NSWorkspace.shared.urlForApplication(toOpen: url),
           app.lastPathComponent != Bundle.main.bundleURL.lastPathComponent {
            Button("Open in Default App") { NSWorkspace.shared.open(url) }
        }
    }
}

/// hosts a view the viewer owns, so it survives swiftui updates.
struct Hosted: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView {
        // let drops reach the pane instead of the document view
        view.unregisterAllDraggedTypes()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

extension NSView {
    func unregisterAllDraggedTypes() {
        unregisterDraggedTypes()
        subviews.forEach { $0.unregisterAllDraggedTypes() }
    }
}
