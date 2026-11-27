// SPDX-License-Identifier: GPL-3.0-only
//
//  PinStore.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

public struct Pin: Codable, Equatable, Sendable {
    public var path: String
    /// security-scoped, so a pin opens even outside a vault folder.
    public var bookmark: Data?

    public init(path: String, bookmark: Data? = nil) {
        self.path = path
        self.bookmark = bookmark
    }
}

/// `pins.json`: `{ "version": 1, "pins": [{ "path": …, "bookmark": … }] }`
public struct PinStore: Sendable {
    private struct File: Codable {
        var version: Int
        var pins: [Pin]
    }

    public let url: URL

    public init(url: URL) { self.url = url }

    /// an unreadable file is set aside, never overwritten.
    public func load() -> [Pin] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if let data = try? Data(contentsOf: url),
           let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1 {
            return file.pins
        }
        let aside = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return []
    }

    public func save(_ pins: [Pin]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: 1, pins: pins)).write(to: url, options: .atomic)
    }
}
