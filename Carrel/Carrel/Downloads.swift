// SPDX-License-Identifier: GPL-3.0-only
//
//  Downloads.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import Observation
import UniformTypeIdentifiers
import WebKit

/// files saved from web tabs. it outlives the tabs, so leaving a page doesn't stop its download.
// shortcut: no progress, pause or list, and quitting drops what is unfinished.
@Observable
final class Downloads: NSObject, WKDownloadDelegate {
    private struct Item {
        let download: WKDownload
        var partial: URL?
        var destination: URL?
    }

    private var items: [ObjectIdentifier: Item] = [:]
    var count: Int { items.count }
    /// shows a finished file that carrel can read.
    @ObservationIgnored var open: (URL) -> Void = { _ in }

    func take(_ download: WKDownload) {
        download.delegate = self
        items[ObjectIdentifier(download)] = Item(download: download)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let key = ObjectIdentifier(download)
        guard panel.runModal() == .OK, let destination = panel.url else {
            items[key] = nil
            return completionHandler(nil)
        }
        // written aside first, so a download that fails can't cost the file it was to replace
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            items[key] = nil
            NSAlert(error: error).runModal()
            return completionHandler(nil)
        }
        let partial = folder.appending(path: destination.lastPathComponent)
        items[key]?.partial = partial
        items[key]?.destination = destination
        completionHandler(partial)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = items.removeValue(forKey: ObjectIdentifier(download)),
              let partial = item.partial, let destination = item.destination else { return }
        defer { try? FileManager.default.removeItem(at: partial.deletingLastPathComponent()) }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
            } else {
                try FileManager.default.moveItem(at: partial, to: destination)
            }
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        if Self.canShow(destination) {
            open(destination)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = items.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if let partial = item.partial { try? FileManager.default.removeItem(at: partial.deletingLastPathComponent()) }
        NSAlert(error: error).runModal()
    }

    private static func canShow(_ url: URL) -> Bool {
        if ["docx", "xlsx", "pptx"].contains(url.pathExtension.lowercased()) { return true }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return [.pdf, .image, .plainText, .commaSeparatedText].contains { type.conforms(to: $0) }
    }
}
