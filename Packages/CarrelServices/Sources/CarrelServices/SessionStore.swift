// SPDX-License-Identifier: GPL-3.0-only
//
//  SessionStore.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// `session.json`: `{ "version": 2, "windows": { "open": [ { "id": …, "layout": … } ], "closed": [ … ] } }`
public struct SessionStore: Sendable {
    static let version = 2

    private struct Version: Decodable {
        var version: Int
    }

    private struct File: Codable {
        var version: Int
        var windows: Windows
    }

    /// before there were several windows.
    private struct Single: Decodable {
        var layout: Layout
    }

    public let url: URL

    public init(url: URL) { self.url = url }

    /// nil when there is no session. an unreadable one is set aside, never overwritten.
    public func load() -> Windows? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url), var windows = Self.decode(data) {
            windows.repair()
            return windows
        }
        let aside = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    private static func decode(_ data: Data) -> Windows? {
        let decoder = JSONDecoder()
        switch (try? decoder.decode(Version.self, from: data))?.version {
        case 1: return (try? decoder.decode(Single.self, from: data)).map { Windows($0.layout) }
        case version: return (try? decoder.decode(File.self, from: data))?.windows
        default: return nil
        }
    }

    public func save(_ windows: Windows) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: Self.version, windows: windows)).write(to: url, options: .atomic)
    }
}
