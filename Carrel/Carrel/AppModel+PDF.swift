// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel+PDF.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import UniformTypeIdentifiers

/// opening, saving and the questions asked before anything is lost.
extension AppModel {
    private static func key(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    /// the shared copy of the file, loaded if need be.
    func pdf(_ url: URL) -> PDFFile? {
        let key = Self.key(url)
        if let file = pdfs.object(forKey: key as NSString) { return file }
        guard let file = PDFFile(url: url, store: pdfStore) else { return nil }
        file.onChange = { [weak self] file in
            guard let self else { return }
            // held strongly while unsaved, so switching tabs keeps its undo history
            let held = file.isDirty ? file : nil
            if unsaved[key] !== held { unsaved[key] = held }
        }
        pdfs.setObject(file, forKey: key as NSString)
        file.onChange(file)
        return file
    }

    func unsavedFile(at path: String) -> PDFFile? { unsaved[Self.key(URL(fileURLWithPath: path))] }

    /// true once the changes are somewhere safe.
    @discardableResult
    func save(_ file: PDFFile) -> Bool {
        guard file.isDirty else { return true }
        if file.protected {
            return offerCopy(file, "This PDF is signed or password protected. Saving over it would break that.")
        }
        do {
            try file.save()
        } catch {
            return offerCopy(file, error.localizedDescription)
        }
        refreshBookmarks(file.url)
        if !UserDefaults.standard.bool(forKey: "toldAboutBackups") {
            UserDefaults.standard.set(true, forKey: "toldAboutBackups")
            tell("Carrel kept your original",
                 "The first time you save a PDF, Carrel keeps a hidden copy of it as it was. "
                     + "The File menu can restore, show or delete that copy.")
        }
        return true
    }

    private func offerCopy(_ file: PDFFile, _ reason: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "“\(file.url.lastPathComponent)” was not saved"
        alert.informativeText = reason
        alert.addButton(withTitle: "Save a Copy…")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn && saveCopy(file)
    }

    @discardableResult
    func saveCopy(_ file: PDFFile) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = file.url.deletingPathExtension().lastPathComponent + " copy.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        // writing over the source here would skip the original backup
        guard Self.key(url) != Self.key(file.url) else {
            tell("Choose a different name", "A copy can't replace the file it was made from.")
            return false
        }
        do {
            try file.saveCopy(to: url)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    /// asks about unsaved changes. false means stay.
    func confirmDiscarding(_ files: [PDFFile]) -> Bool {
        guard !files.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = files.count == 1
            ? "Save changes to “\(files[0].url.lastPathComponent)”?"
            : "Save changes to \(files.count) PDFs?"
        alert.informativeText = "Unsaved annotations are lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard files.allSatisfy({ save($0) }) else { return false }
            // still dirty means the marks went into a copy instead
            files.filter(\.isDirty).forEach(forget)
            return true
        case .alertThirdButtonReturn:
            files.forEach(forget)
            return true
        default:
            return false
        }
    }

    private func forget(_ file: PDFFile) {
        file.discard()
        pdfs.removeObject(forKey: Self.key(file.url) as NSString)
        unsaved[Self.key(file.url)] = nil
    }

    func revert(_ file: PDFFile) {
        guard file.originalBackup != nil else {
            return tell("Nothing to revert", PDFStore.Failure.noOriginal.localizedDescription)
        }
        guard confirm("Revert to the original?",
                      "Every annotation added since the first save in Carrel is removed.", "Revert") else { return }
        do {
            try file.revert()
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        forget(file)
        refreshBookmarks(file.url)
        reload(file.url)
    }

    func showOriginal(_ file: PDFFile) {
        guard let backup = file.originalBackup else {
            return tell("No backup", PDFStore.Failure.noOriginal.localizedDescription)
        }
        NSWorkspace.shared.activateFileViewerSelecting([backup])
    }

    func deleteOriginal(_ file: PDFFile) {
        guard file.originalBackup != nil else {
            return tell("No backup", PDFStore.Failure.noOriginal.localizedDescription)
        }
        guard confirm("Delete the original backup?", "You won't be able to revert this file.", "Delete") else { return }
        do {
            try file.deleteOriginal()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func tell(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    private func confirm(_ title: String, _ detail: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
