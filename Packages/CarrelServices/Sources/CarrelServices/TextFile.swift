// SPDX-License-Identifier: GPL-3.0-only
//
//  TextFile.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

public enum TextFile {
    /// larger files would freeze the interface.
    public static let limit = 25 * 1024 * 1024

    public enum Failure: LocalizedError, Equatable {
        case tooLarge, notText

        public var errorDescription: String? {
            switch self {
            case .tooLarge: "This file is larger than 25 MB, too big to show as text."
            case .notText: "This file does not look like text."
            }
        }
    }

    public static func read(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // read one byte past the limit rather than trusting a size that can change
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw Failure.tooLarge }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) { return text }
        guard !data.contains(0) else { throw Failure.notText }
        if let text = String(data: data, encoding: .utf8) { return text }
        guard let text = String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
        else { throw Failure.notText }
        return text
    }
}
