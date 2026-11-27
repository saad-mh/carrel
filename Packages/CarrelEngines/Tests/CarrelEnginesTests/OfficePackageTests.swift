// SPDX-License-Identifier: GPL-3.0-only
//
//  OfficePackageTests.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelEngines

final class OfficePackageTests: XCTestCase {
    private let body = Data(String(repeating: "carrel ", count: 100).utf8)

    func testReadsStoredAndDeflated() throws {
        for deflate in [false, true] {
            let package = try OfficePackage(data: zip([("a/b.xml", body)], deflate: deflate))
            XCTAssertEqual(try package.part("a/b.xml"), body)
            XCTAssertNil(try package.part("missing"))
        }
    }

    func testRefusesHostileFiles() {
        func open(_ data: Data, limits: OfficePackage.Limits = .init()) throws {
            _ = try OfficePackage(data: data, limits: limits).part("a")
        }
        XCTAssertThrowsError(try open(zip([("../a", body)])))
        XCTAssertThrowsError(try open(zip([("a", body)], flags: 1)))
        XCTAssertThrowsError(try open(zip([("a", body)], deflate: true, claiming: 10)))
        XCTAssertThrowsError(try open(zip([("a", body)]), limits: .init(entry: 10)))
        XCTAssertThrowsError(try open(zip([("a", body)]), limits: .init(count: 0)))
        XCTAssertThrowsError(try open(Data("PK nonsense".utf8)))
        XCTAssertThrowsError(try open(Data("plain text".utf8)))
        XCTAssertThrowsError(try open(zip([("a", body)]).dropLast(30)))
    }

    func testRefusesEntities() {
        let bomb = "<?xml version=\"1.0\"?><!DOCTYPE a [<!ENTITY x \"xx\">]><a>&x;</a>"
        XCTAssertThrowsError(try XMLNode.parse(Data(bomb.utf8)))
        let deep = String(repeating: "<a>", count: 200) + String(repeating: "</a>", count: 200)
        XCTAssertThrowsError(try XMLNode.parse(Data(deep.utf8)))
    }
}
