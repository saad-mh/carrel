// SPDX-License-Identifier: GPL-3.0-only
//
//  EditorTextView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices

/// a plain text editor that understands what is on the clipboard.
final class EditorTextView: NSTextView {
    /// returns a link to the saved image, or nil if this note can't hold one.
    var addImage: (Data, _ ext: String) -> String? = { _, _ in nil }
    var onEscape: (() -> Void)?
    var onWindow: (() -> Void)?

    private static let imageExtensions = ["png", "jpg", "jpeg", "gif", "heic", "tiff", "webp"]

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }

    // without these, paste is greyed out for a copied screenshot
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .fileURL]
    }

    override func paste(_ sender: Any?) {
        if !paste(from: .general) { super.paste(sender) }
    }

    /// images become files in `assets`; a url over a selection becomes a link.
    func paste(from board: NSPasteboard) -> Bool {
        guard isEditable else { return false }
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            as? [URL] ?? []).filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
        if !files.isEmpty {
            insert(images: files.compactMap { url in
                (try? Data(contentsOf: url)).map { ($0, url.pathExtension.lowercased()) }
            })
            return true
        }
        guard let string = board.string(forType: .string) else {
            if let png = board.data(forType: .png) {
                insert(images: [(png, "png")])
                return true
            }
            guard let tiff = board.data(forType: .tiff),
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
            else { return false }
            insert(images: [(png, "png")])
            return true
        }
        let address = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selectedRange().length > 0, !address.contains(where: \.isWhitespace),
              let url = URL(string: address), ["http", "https"].contains(url.scheme) else { return false }
        apply(MarkdownEdit.link(self.string, selectedRange(), url: address))
        return true
    }

    private func insert(images: [(Data, String)]) {
        let links = images.compactMap { addImage($0.0, $0.1) }.map { "![](\($0))" }
        guard !links.isEmpty else { return NSSound.beep() }
        insertText(links.joined(separator: "\n"), replacementRange: selectedRange())
    }

    /// a toolbar or menu change, undoable like typing.
    func apply(_ edit: MarkdownEdit) {
        guard isEditable, shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
        textStorage?.replaceCharacters(in: edit.range,
                                       with: NSAttributedString(string: edit.text, attributes: typingAttributes))
        didChangeText()
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
    }

    override func keyDown(with event: NSEvent) {
        // text views take escape for word completion
        if event.keyCode == 53, !hasMarkedText(), let onEscape { return onEscape() }
        super.keyDown(with: event)
    }
}
