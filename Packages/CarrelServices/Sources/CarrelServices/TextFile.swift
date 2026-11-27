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
        try decode(contents(of: url)).text
    }

    static func contents(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // read one byte past the limit rather than trusting a size that can change
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw Failure.tooLarge }
        return data
    }

    /// the encoding comes back too, so an edited file can be written as it was found.
    static func decode(_ data: Data) throws -> (text: String, encoding: String.Encoding) {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) { return (text, .utf16) }
        guard !data.contains(0) else { throw Failure.notText }
        for encoding in [String.Encoding.utf8, .windowsCP1252, .isoLatin1] {
            if let text = String(data: data, encoding: encoding) { return (text, encoding) }
        }
        throw Failure.notText
    }
}
