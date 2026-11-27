// SPDX-License-Identifier: GPL-3.0-only
//
//  Note.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// one text file being edited, saved as you type.
///
/// when the file can't be written, or changed behind our back, the text goes to
/// `drafts/notes/<hash of path>.json` instead and comes back on the next open.
public struct Note: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case changedOnDisk

        public var errorDescription: String? { "This file changed on disk while you were editing it." }
    }

    private struct Draft: Codable {
        var base: String
        var text: String
    }

    public private(set) var url: URL
    /// what the editor should show: the file, or unsaved text recovered from a draft.
    public private(set) var text: String
    private let drafts: URL
    /// hash of the file the text was last in step with.
    private var base: String
    private var encoding: String.Encoding
    private var bom: Bool
    private var followsTitle: Bool

    /// `directory` is carrel's own folder.
    public init(url: URL, directory: URL) throws {
        self.url = url
        drafts = directory.appending(path: "drafts/notes")
        let data = try TextFile.contents(of: url)
        let decoded = try TextFile.decode(data)
        base = PDFStore.hash(data)
        encoding = decoded.encoding
        bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        text = decoded.text
        followsTitle = Self.follows(url, decoded.text)
        if let data = try? Data(contentsOf: draftURL), let draft = try? JSONDecoder().decode(Draft.self, from: data),
           draft.text != text {
            text = draft.text
            base = draft.base
        }
    }

    private var draftURL: URL { drafts.appending(path: PDFStore.hash(Data(url.path.utf8)) + ".json") }

    private func data(_ text: String) -> Data {
        // text the old encoding can't hold is written as utf-8 rather than lost
        let body = text.data(using: encoding) ?? Data(text.utf8)
        return bom && !body.starts(with: [0xEF, 0xBB, 0xBF]) ? Data([0xEF, 0xBB, 0xBF]) + body : body
    }

    /// writes `new` to the file. true if the file was rewritten.
    /// `overwriting` replaces whatever is there, once the user has said so.
    @discardableResult
    public mutating func save(_ new: String, overwriting: Bool = false) throws -> Bool {
        text = new
        let next = data(new)
        do {
            let current = try? TextFile.contents(of: url)
            if current == next {
                base = PDFStore.hash(next)
                removeDraft()
                return false
            }
            if !overwriting, current.map(PDFStore.hash) != base { throw Failure.changedOnDisk }
            if current == nil {
                try next.write(to: url, options: .atomic)
            } else {
                try PDFStore.replace(url, with: next)
            }
        } catch {
            try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
            try JSONEncoder().encode(Draft(base: base, text: new)).write(to: draftURL, options: .atomic)
            throw error
        }
        base = PDFStore.hash(next)
        removeDraft()
        return true
    }

    /// the file's text if someone else changed it, which the note now holds.
    /// call only with nothing unsaved.
    public mutating func reload() -> String? {
        guard let data = try? TextFile.contents(of: url), PDFStore.hash(data) != base,
              let decoded = try? TextFile.decode(data) else { return nil }
        base = PDFStore.hash(data)
        encoding = decoded.encoding
        bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        text = decoded.text
        return text
    }

    /// drops the draft and takes the file as it is.
    public mutating func discard() {
        removeDraft()
        base = ""
        _ = reload()
    }

    private func removeDraft() {
        try? FileManager.default.removeItem(at: draftURL)
    }

    // MARK: - naming

    private static let stamp = "yyyy-MM-dd HH.mm.ss"

    /// a new empty note, named by date and time.
    public static func create(in folder: URL, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = stamp
        let url = unused(formatter.string(from: now), "md", in: folder)
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }

    static func unused(_ name: String, _ ext: String, in folder: URL, keeping: URL? = nil) -> URL {
        var url = folder.appending(path: "\(name).\(ext)")
        var count = 2
        while url.lastPathComponent != keeping?.lastPathComponent,
              FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(name) \(count).\(ext)")
            count += 1
        }
        return url
    }

    /// the first line with words in it, fit for a file name.
    static func title(of text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            // a name reads better without the markup, and an image is no name at all
            let plain = line.replacing(#/!\[[^\]]*\]\([^)]*\)/#, with: "")
                .replacing(#/\[([^\]]*)\]\([^)]*\)/#) { $0.1 }
                .replacing(#/\*|`|~~|^[\s#>+-]*(\[[ xX]\])?/#, with: "")
            let words = plain.drop { " \t.".contains($0) }
                .map { "/:\\".contains($0) || $0 == "\t" ? " " : String($0) }.joined()
            let name = String(words.prefix(60)).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { return name }
        }
        return nil
    }

    /// true while the name is still ours to choose: a timestamp, or the first line.
    private static func follows(_ url: URL, _ text: String) -> Bool {
        var name = url.deletingPathExtension().lastPathComponent
        if name.wholeMatch(of: #/\d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d( \d+)?/#) != nil { return true }
        guard let title = title(of: text) else { return false }
        if name != title { name = name.replacing(#/ \d+$/#, with: "") }
        return name == title
    }

    /// renames the file after its first line. returns the new url if it moved.
    public mutating func followTitle() throws -> URL? {
        guard followsTitle, let title = Self.title(of: text) else { return nil }
        let next = Self.unused(title, url.pathExtension, in: url.deletingLastPathComponent(), keeping: url)
        guard next.lastPathComponent != url.lastPathComponent else { return nil }
        // a change of case only is the same file, which moveItem refuses
        if next.path.lowercased() == url.path.lowercased() { return nil }
        try FileManager.default.moveItem(at: url, to: next)
        url = next
        return next
    }

    // MARK: - images

    /// saves into `<root>/assets` and returns the link to use from `note`.
    public static func addImage(_ data: Data, ext: String, root: URL, note: URL) throws -> String {
        let folder = root.appending(path: "assets")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = unused("image " + String(PDFStore.hash(data).prefix(8)), ext, in: folder)
        try data.write(to: image, options: .withoutOverwriting)
        return link(from: note.deletingLastPathComponent(), to: image)
    }

    /// a relative, percent-encoded path, so notes survive the folder moving.
    static func link(from folder: URL, to file: URL) -> String {
        let from = folder.standardizedFileURL.pathComponents
        let to = file.standardizedFileURL.pathComponents
        let shared = zip(from, to).prefix { $0 == $1 }.count
        let parts = Array(repeating: "..", count: from.count - shared) + to.dropFirst(shared)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))
        return parts.joined(separator: "/").addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
