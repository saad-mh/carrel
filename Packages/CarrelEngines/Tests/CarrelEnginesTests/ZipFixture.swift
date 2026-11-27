// SPDX-License-Identifier: GPL-3.0-only
//
//  ZipFixture.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// a zip with stored or deflated entries. checksums are left zero; the reader ignores them.
func zip(_ files: [(String, Data)], deflate: Bool = false, flags: Int = 0, claiming size: Int? = nil) -> Data {
    func le(_ value: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(value >> (8 * $0) & 0xFF) }) }
    var out = Data()
    var directory = Data()
    for (name, body) in files {
        // foundation's zlib is raw deflate, the same as zip
        let packed = deflate ? try! (body as NSData).compressed(using: .zlib) as Data : body
        let sizes = le(0, 4) + le(packed.count, 4) + le(size ?? body.count, 4)
        let common = le(20, 2) + le(flags, 2) + le(deflate ? 8 : 0, 2) + le(0, 4) + sizes
        let offset = out.count
        out += le(0x0403_4B50, 4) + common + le(name.utf8.count, 2) + le(0, 2) + Data(name.utf8) + packed
        directory += le(0x0201_4B50, 4) + le(20, 2) + common + le(name.utf8.count, 2)
        directory += le(0, 8) + le(0, 4) + le(offset, 4) + Data(name.utf8)
    }
    let end = le(0x0605_4B50, 4) + le(0, 4) + le(files.count, 2) + le(files.count, 2)
        + le(directory.count, 4) + le(out.count, 4) + le(0, 2)
    return out + directory + end
}
