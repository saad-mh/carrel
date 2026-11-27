// SPDX-License-Identifier: GPL-3.0-only
//
//  TextViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import SwiftUI

/// read-only text, such as code.
final class TextViewer: DocumentViewer {
    private let scroll = NSTextView.scrollableTextView()
    private var pending: ViewState?
    private var scale: Double
    private let settle = Settle()
    private var textView: NSTextView { scroll.documentView as! NSTextView }

    init(text: String, state: ViewState) {
        pending = state
        scale = state.zoom ?? 1
        textView.string = text
        textView.isEditable = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.textColor = .textColor
        applyFont()
    }

    var body: AnyView {
        AnyView(Hosted(view: scroll).onAppear { self.restoreWhenSettled() })
    }

    private func applyFont() {
        textView.font = .monospacedSystemFont(ofSize: 13 * scale, weight: .regular)
    }

    private func restoreWhenSettled() {
        settle { [weak self] in self?.restore() }
    }

    private func restore() {
        guard let state = pending, scroll.frame.height > 0 else { return }
        if let y = state.y, let container = textView.textContainer {
            // text is laid out lazily; lay it out before jumping into it
            textView.layoutManager?.ensureLayout(for: container)
            textView.scroll(NSPoint(x: 0, y: y))
        }
        pending = nil
    }

    func capture() -> ViewState {
        if let pending { return pending }
        return ViewState(y: scroll.contentView.bounds.origin.y, zoom: scale == 1 ? nil : scale)
    }

    func zoom(_ zoom: Zoom) {
        switch zoom {
        case .in: scale = min(scale * 1.15, 4)
        case .out: scale = max(scale / 1.15, 0.5)
        case .actual, .fit: scale = 1
        }
        applyFont()
    }

    func reading(_ done: @escaping (Reading?) -> Void) { done(textView.reading) }

    func find() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.window?.makeFirstResponder(textView)
        textView.performTextFinderAction(item)
    }
}
