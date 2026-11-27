// SPDX-License-Identifier: GPL-3.0-only
//
//  PDFStore.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import CryptoKit
import Foundation

/// one annotation, as plain values.
public struct Mark: Codable, Equatable, Sendable {
    public var page: Int
    public var type: String
    /// x, y, width, height
    public var bounds: [Double]
    /// red, green, blue, alpha
    public var color: [Double]
    /// markup corners and ink strokes, as x, y pairs relative to `bounds`
    public var quads: [Double]
    public var strokes: [[Double]]
    public var lineWidth: Double
    public var text: String?
    public var author: String?
    /// a note whose text shows only on hover
    public var minimized: Bool?
    /// a see-through highlighter stroke
    public var shade: Bool?

    public init(page: Int, type: String, bounds: [Double], color: [Double], quads: [Double] = [],
                strokes: [[Double]] = [], lineWidth: Double = 1, text: String? = nil, author: String? = nil,
                minimized: Bool? = nil, shade: Bool? = nil) {
        self.page = page
        self.type = type
        self.bounds = bounds
        self.color = color
        self.quads = quads
        self.strokes = strokes
        self.lineWidth = lineWidth
        self.text = text
        self.author = author
        self.minimized = minimized
        self.shade = shade
    }
}

/// points at an annotation already in the file.
public struct MarkRef: Codable, Equatable, Sendable {
    public var page: Int
    public var type: String
    public var bounds: [Double]

    public init(page: Int, type: String, bounds: [Double]) {
        self.page = page
        self.type = type
        self.bounds = bounds
    }

    public func matches(_ other: MarkRef) -> Bool {
        page == other.page && type == other.type && bounds.count == other.bounds.count
            && zip(bounds, other.bounds).allSatisfy { abs($0 - $1) < 0.5 }
    }
}

/// unsaved changes, relative to the file on disk.
public struct Draft: Codable, Equatable, Sendable {
    public var added: [Mark]
    public var removed: [MarkRef]

    public init(added: [Mark] = [], removed: [MarkRef] = []) {
        self.added = added
        self.removed = removed
    }

    public var isEmpty: Bool { added.isEmpty && removed.isEmpty }
}

/// drafts, original backups and safe replacement of pdfs.
///
/// `originals/<hash>.pdf` is an untouched file. `originals/<hash>.from` names the original
/// behind a version carrel saved, so a moved or renamed file still finds it.
public struct PDFStore: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case changedOnDisk, noOriginal

        public var errorDescription: String? {
            switch self {
            case .changedOnDisk: "This file changed on disk since you opened it."
            case .noOriginal: "There is no original backup for this file."
            }
        }
    }

    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// a signature's byte range can't be compressed away, and rewriting the file breaks it.
    public static func isSigned(_ data: Data) -> Bool {
        data.range(of: Data("/ByteRange".utf8)) != nil
    }

    // MARK: - drafts, keyed by the hash of the file they apply to

    private func draftURL(_ hash: String) -> URL { directory.appending(path: "drafts/\(hash).json") }

    /// an unreadable draft is set aside, never overwritten.
    public func draft(for hash: String) -> Draft? {
        let url = draftURL(hash)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url), let draft = try? JSONDecoder().decode(Draft.self, from: data) {
            return draft
        }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("unreadable-\(UUID())"))
        return nil
    }

    /// an empty draft removes the file.
    public func setDraft(_ draft: Draft, for hash: String) throws {
        let url = draftURL(hash)
        if draft.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        } else {
            try write(JSONEncoder().encode(draft), to: url)
        }
    }

    // MARK: - originals

    private func backupURL(_ hash: String) -> URL { directory.appending(path: "originals/\(hash).pdf") }
    private func markerURL(_ hash: String) -> URL { directory.appending(path: "originals/\(hash).from") }

    /// the untouched file behind the version with this hash.
    public func original(for hash: String) -> URL? {
        guard let origin = try? String(contentsOf: markerURL(hash), encoding: .utf8), origin != hash else { return nil }
        let backup = backupURL(origin)
        return FileManager.default.fileExists(atPath: backup.path) ? backup : nil
    }

    public func deleteOriginal(for hash: String) throws {
        guard let backup = original(for: hash) else { throw Failure.noOriginal }
        try FileManager.default.removeItem(at: backup)
        try? FileManager.default.removeItem(at: markerURL(hash))
    }

    // MARK: - writing the user's file

    /// writes `new` over the file whose hash was `base`, keeping the original. returns the new hash.
    @discardableResult
    public func save(_ new: Data, to url: URL, replacing base: String) throws -> String {
        let current = try Data(contentsOf: url)
        guard Self.hash(current) == base else { throw Failure.changedOnDisk }
        let origin = original(for: base)?.deletingPathExtension().lastPathComponent ?? base
        if !FileManager.default.fileExists(atPath: backupURL(origin).path) {
            try write(current, to: backupURL(origin))
        }
        let hash = Self.hash(new)
        // recorded before the file changes, so a crash never strands the backup
        try write(Data(origin.utf8), to: markerURL(hash))
        try Self.replace(url, with: new)
        return hash
    }

    public func revert(_ url: URL) throws {
        let current = Self.hash(try Data(contentsOf: url))
        guard let backup = original(for: current) else { throw Failure.noOriginal }
        try Self.replace(url, with: Data(contentsOf: backup))
    }

    /// atomic. the temporary file lives where the sandbox allows, not beside the target.
    static func replace(_ url: URL, with data: Data) throws {
        let target = url.resolvingSymlinksInPath()
        let manager = FileManager.default
        guard manager.isWritableFile(atPath: target.path) else { throw CocoaError(.fileWriteNoPermission) }
        let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: target, create: true)
        defer { try? manager.removeItem(at: folder) }
        let temporary = folder.appending(path: target.lastPathComponent)
        try data.write(to: temporary, options: .withoutOverwriting)
        _ = try manager.replaceItemAt(target, withItemAt: temporary)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
