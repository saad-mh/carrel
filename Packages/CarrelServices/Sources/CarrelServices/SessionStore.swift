// SPDX-License-Identifier: GPL-3.0-only
//
//  SessionStore.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// `session.json`: `{ "version": 1, "layout": { "root": …, "focused": … } }`
public struct SessionStore: Sendable {
    static let version = 1

    private struct File: Codable {
        var version: Int
        var layout: Layout
    }

    public let url: URL

    public init(url: URL) { self.url = url }

    /// nil when there is no session. an unreadable one is set aside, never overwritten.
    public func load() -> Layout? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url),
           let file = try? JSONDecoder().decode(File.self, from: data),
           file.version == Self.version {
            var layout = file.layout
            layout.repair()
            return layout
        }
        let aside = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    public func save(_ layout: Layout) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: Self.version, layout: layout)).write(to: url, options: .atomic)
    }
}
