// SPDX-License-Identifier: GPL-3.0-only
//
//  Package+OOXML.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Compression
import Foundation

public enum OfficeError: LocalizedError, Equatable {
    case notOffice, encrypted, tooLarge, damaged

    public var errorDescription: String? {
        switch self {
        case .notOffice: "This is not a file Carrel can read. Old formats such as .doc and .xls are not supported."
        case .encrypted: "This file is password protected, which Carrel does not support."
        case .tooLarge: "This file is too large to open."
        case .damaged: "This file is damaged."
        }
    }
}

/// the zip inside an office file, read in memory. nothing is ever written to disk.
final class OfficePackage {
    struct Limits {
        var file = 200 << 20
        var entry = 50 << 20
        var total = 200 << 20
        var count = 5000
    }

    private struct Entry {
        let method: Int, offset: Int, packed: Int, size: Int
    }

    private let data: Data
    private let limits: Limits
    private var entries: [String: Entry] = [:]
    private var spent = 0

    init(data: Data, limits: Limits = Limits()) throws {
        self.data = Data(data) // indices from zero
        self.limits = limits
        guard data.count <= limits.file else { throw OfficeError.tooLarge }
        // a password protected office file is an ole container, not a zip
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
            throw data.range(of: Data("E\0n\0c\0r\0y\0p\0t\0".utf8)) == nil ? OfficeError.notOffice : .encrypted
        }
        guard data.starts(with: [0x50, 0x4B]) else { throw OfficeError.notOffice }
        try readDirectory()
    }

    private func number(_ offset: Int, _ bytes: Int) throws -> Int {
        guard offset >= 0, offset + bytes <= data.count else { throw OfficeError.damaged }
        return (0..<bytes).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) }
    }

    private func readDirectory() throws {
        // the end record sits last, before a comment of at most 64 kb
        var end = data.count - 22
        while end >= 0, end >= data.count - 22 - 0xFFFF, try number(end, 4) != 0x0605_4B50 { end -= 1 }
        guard end >= 0, try number(end, 4) == 0x0605_4B50 else { throw OfficeError.damaged }
        let count = try number(end + 10, 2)
        var at = try number(end + 16, 4)
        // shortcut: no zip64. office writes it only past 4 gb or 65535 entries, both over the limits
        guard count <= limits.count else { throw OfficeError.tooLarge }

        for _ in 0..<count {
            guard try number(at, 4) == 0x0201_4B50 else { throw OfficeError.damaged }
            guard try number(at + 8, 2) & 1 == 0 else { throw OfficeError.encrypted }
            let nameLength = try number(at + 28, 2)
            guard at + 46 + nameLength <= data.count else { throw OfficeError.damaged }
            let name = String(decoding: data[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            guard !name.split(separator: "/").contains("..") else { throw OfficeError.damaged }
            entries[name] = Entry(method: try number(at + 10, 2), offset: try number(at + 42, 4),
                                  packed: try number(at + 20, 4), size: try number(at + 24, 4))
            at += 46 + nameLength + (try number(at + 30, 2)) + (try number(at + 32, 2))
        }
    }

    /// nil when there is no such part.
    func part(_ name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        spent += entry.size
        guard entry.size <= limits.entry, spent <= limits.total else { throw OfficeError.tooLarge }
        guard try number(entry.offset, 4) == 0x0403_4B50 else { throw OfficeError.damaged }
        let start = entry.offset + 30 + (try number(entry.offset + 26, 2)) + (try number(entry.offset + 28, 2))
        guard start + entry.packed <= data.count else { throw OfficeError.damaged }
        let packed = data.subdata(in: start..<(start + entry.packed))

        switch entry.method {
        case 0:
            guard packed.count == entry.size else { throw OfficeError.damaged }
            return packed
        case 8:
            if entry.size == 0 { return Data() }
            // one byte spare, so a part longer than it claims is caught rather than cut
            var out = Data(count: entry.size + 1)
            let written = out.withUnsafeMutableBytes { target in
                packed.withUnsafeBytes { source in
                    compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, entry.size + 1,
                                              source.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw OfficeError.damaged }
            return out.prefix(entry.size)
        default:
            throw OfficeError.damaged
        }
    }
}

extension OfficePackage {
    struct Relation {
        let type: String, target: String, external: Bool
    }

    func relationships(of part: String) throws -> [String: Relation] {
        var folder = part.split(separator: "/").map(String.init)
        let file = folder.popLast() ?? ""
        let path = (folder + ["_rels", file + ".rels"]).joined(separator: "/")
        var found: [String: Relation] = [:]
        for node in try self.part(path).map(XMLNode.parse)?.children ?? [] {
            guard let id = node["Id"], let target = node["Target"] else { continue }
            let external = node["TargetMode"] == "External"
            // targets are relative to the part, and only ever name an entry in the zip
            var names = target.hasPrefix("/") ? [] : folder
            if !external {
                for name in target.split(separator: "/") {
                    if name == ".." { _ = names.popLast() } else if name != "." { names.append(String(name)) }
                }
            }
            found[id] = Relation(type: String(node["Type"]?.split(separator: "/").last ?? ""),
                                 target: external ? target : names.joined(separator: "/"), external: external)
        }
        return found
    }
}
