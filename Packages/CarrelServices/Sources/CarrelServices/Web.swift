// SPDX-License-Identifier: GPL-3.0-only
//
//  Web.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

public enum WebAddress {
    /// what was typed: an address, or else words to search for. nil when there is nothing to open.
    public static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: text) }
        let host = lower.prefix { !"/?#".contains($0) }
        if !text.contains(where: \.isWhitespace),
           host.contains(".") || host == "localhost" || host.hasPrefix("localhost:") {
            return URL(string: "https://" + text)
        }
        var search = URLComponents(string: "https://duckduckgo.com/")
        search?.queryItems = [URLQueryItem(name: "q", value: text)]
        return search?.url
    }
}

public enum ContentRules {
    // shortcut: a short hand-written list; fetch a maintained filter list if ads slip through.
    static let hosts = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com",
        "googletagmanager.com", "google-analytics.com", "adservice.google.com", "amazon-adsystem.com",
        "adnxs.com", "adsrvr.org", "rubiconproject.com", "pubmatic.com", "openx.net", "criteo.com",
        "criteo.net", "taboola.com", "outbrain.com", "scorecardresearch.com", "quantserve.com",
        "hotjar.com", "mixpanel.com", "fullstory.com", "connect.facebook.net", "ads-twitter.com",
        "analytics.tiktok.com", "clarity.ms",
    ]

    /// webkit content rules that stop other sites' pages loading from these hosts.
    public static var json: String {
        let rules = hosts.map { host -> [String: Any] in
            let pattern = host.replacingOccurrences(of: ".", with: "\\.")
            return ["trigger": ["url-filter": "^[^:]+://+([^:/]+\\.)?\(pattern)[:/]", "load-type": ["third-party"]],
                    "action": ["type": "block"]]
        }
        let data = try? JSONSerialization.data(withJSONObject: rules)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

public struct Bookmark: Codable, Equatable, Sendable {
    public var url: String
    public var title: String

    public init(url: String, title: String) {
        self.url = url
        self.title = title
    }
}

/// `bookmarks.json`: `{ "version": 1, "bookmarks": [{ "url": …, "title": … }] }`
public struct BookmarkStore: Sendable {
    private struct File: Codable {
        var version: Int
        var bookmarks: [Bookmark]
    }

    public let url: URL

    public init(url: URL) { self.url = url }

    /// an unreadable file is set aside, never overwritten.
    public func load() -> [Bookmark] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if let data = try? Data(contentsOf: url),
           let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1 {
            return file.bookmarks
        }
        let aside = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return []
    }

    public func save(_ bookmarks: [Bookmark]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: 1, bookmarks: bookmarks)).write(to: url, options: .atomic)
    }
}
