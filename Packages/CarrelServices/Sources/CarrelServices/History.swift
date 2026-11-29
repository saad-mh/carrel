// SPDX-License-Identifier: GPL-3.0-only
//
//  History.swift
//  CarrelServices
//
//  Created by Saad on 29/11/26.
//

import Foundation
import UniformTypeIdentifiers

public enum HistoryKind: String, Codable, CaseIterable, Sendable {
    case pdf, word, sheet, slides, text, image, note, web

    /// by extension, matching what the viewers open. `note` is the caller's to know.
    public init(file url: URL, note: Bool = false) {
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        if note { self = .note }
        else if type?.conforms(to: .pdf) == true { self = .pdf }
        else if type?.conforms(to: .image) == true { self = .image }
        else if ["docx", "docm", "dotx", "dotm"].contains(ext) { self = .word }
        else if ["xlsx", "xlsm", "xltx", "xltm", "csv", "tsv"].contains(ext) { self = .sheet }
        else if ["pptx", "pptm", "ppsx", "ppsm", "potx", "potm"].contains(ext) { self = .slides }
        else { self = .text }
    }
}

public struct HistoryEntry: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var kind: HistoryKind
    public var title: String
    /// a file path, or a web address.
    public var location: String
    public var opened: Date
    /// opens of this location up to and including this one.
    public var count: Int
    /// security-scoped, so a file can be opened again from here.
    public var bookmark: Data?
}

public enum HistorySort: Sendable { case recent, most }

/// what was opened, newest first.
public struct History: Equatable, Sendable {
    /// opening the same place again this soon updates its entry.
    static let window: TimeInterval = 5 * 60

    public private(set) var entries: [HistoryEntry]

    public init(entries: [HistoryEntry] = []) { self.entries = entries }

    public mutating func record(_ kind: HistoryKind, title: String, location: String, bookmark: Data? = nil,
                                at now: Date = Date()) {
        var entry = HistoryEntry(kind: kind, title: title, location: location, opened: now, count: 1,
                                 bookmark: bookmark)
        if let index = entries.firstIndex(where: { $0.location == location }) {
            let last = entries[index]
            entry.count = last.count + 1
            if now.timeIntervalSince(last.opened) < Self.window {
                entry.id = last.id
                entries.remove(at: index)
            }
        }
        entries.insert(entry, at: 0)
    }

    /// a page's title arrives after the page.
    public mutating func retitle(_ location: String, to title: String) {
        guard let index = entries.firstIndex(where: { $0.location == location }) else { return }
        entries[index].title = title
    }

    /// follows a renamed file.
    public mutating func relocate(_ path: String, to new: String, title: String) {
        for index in entries.indices where entries[index].location == path {
            entries[index].location = new
            entries[index].title = title
        }
    }

    public mutating func setBookmark(_ bookmark: Data, for location: String) {
        for index in entries.indices where entries[index].location == location {
            entries[index].bookmark = bookmark
        }
    }

    public mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
    public mutating func removeAll(at location: String) { entries.removeAll { $0.location == location } }

    /// drops entries older than `days`. zero keeps everything.
    public mutating func prune(days: Int, now: Date = Date()) {
        guard days > 0 else { return }
        let oldest = now.addingTimeInterval(-Double(days) * 86_400)
        entries.removeAll { $0.opened < oldest }
    }

    /// no kinds means every kind. `most` lists each location once, by its latest entry.
    public func matching(_ kinds: Set<HistoryKind> = [], query: String = "",
                         sort: HistorySort = .recent) -> [HistoryEntry] {
        var found = kinds.isEmpty ? entries : entries.filter { kinds.contains($0.kind) }
        if !query.allSatisfy(\.isWhitespace) {
            let items = found.map {
                Fuzzy.Item(url: URL(filePath: "/" + $0.id.uuidString, directoryHint: .notDirectory), label: $0.location + "/" + $0.title)
            }
            let hits = Set(Fuzzy.search(query, in: items, limit: items.count).map(\.url.lastPathComponent))
            found = found.filter { hits.contains($0.id.uuidString) }
        }
        guard sort == .most else { return found }
        var seen: Set<String> = []
        return found.filter { seen.insert($0.location).inserted }
            .sorted { ($0.count, $0.opened) > ($1.count, $1.opened) }
    }

    /// entries already newest first, cut where the day changes.
    public static func days(_ entries: [HistoryEntry],
                            calendar: Calendar = .current) -> [(day: Date, entries: [HistoryEntry])] {
        var days: [(day: Date, entries: [HistoryEntry])] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.opened)
            if days.last?.day == day {
                days[days.count - 1].entries.append(entry)
            } else {
                days.append((day, [entry]))
            }
        }
        return days
    }
}

public enum HistoryAddress {
    /// the address as history keeps it. the query is dropped unless `keepQuery`, and then only
    /// for `hosts` and their subdomains when a list is given.
    public static func stored(_ url: URL, keepQuery: Bool = false, hosts: [String]? = nil) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "" }
        // never keep a password
        parts.user = nil
        parts.password = nil
        let host = parts.host?.lowercased() ?? ""
        let listed = hosts.map { list in
            list.contains { host == $0.lowercased() || host.hasSuffix("." + $0.lowercased()) }
        } ?? true
        if !(keepQuery && listed) {
            parts.query = nil
            // sign-ins put tokens after `#` too; plain anchors stay
            if parts.fragment?.contains(where: { "=?&".contains($0) }) == true { parts.fragment = nil }
        }
        return parts.string ?? ""
    }

    /// hosts as typed in settings: separated by commas or spaces, addresses allowed.
    public static func hosts(_ typed: String) -> [String] {
        typed.split { $0 == "," || $0.isWhitespace }.compactMap {
            let text = String($0)
            return URL(string: text.contains("://") ? text : "https://" + text)?.host()
        }
    }
}

/// `history.json`: `{ "version": 1, "entries": [{ "id": …, "kind": …, "location": …, … }] }`
public struct HistoryStore: Sendable {
    private struct File: Codable {
        var version: Int
        var entries: [HistoryEntry]
    }

    public let url: URL

    public init(url: URL) { self.url = url }

    /// an unreadable file is set aside, never overwritten.
    public func load() -> History {
        guard FileManager.default.fileExists(atPath: url.path) else { return History() }
        if let data = try? Data(contentsOf: url),
           let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1 {
            return History(entries: file.entries)
        }
        let aside = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return History()
    }

    // shortcut: the whole file is rewritten; move to sqlite if "forever" histories make saves slow.
    public func save(_ history: History) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(File(version: 1, entries: history.entries)).write(to: url, options: .atomic)
    }
}
