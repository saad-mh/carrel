// SPDX-License-Identifier: GPL-3.0-only
//
//  PDFStoreTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class PDFStoreTests: XCTestCase {
    private var folder: URL!
    private var store: PDFStore!
    private var file: URL!
    private let original = Data("original".utf8)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = PDFStore(directory: folder.appending(path: "data"))
        file = folder.appending(path: "a.pdf")
        try original.write(to: file)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testRevertRestoresTheFirstVersionAfterSeveralSaves() throws {
        let first = try store.save(Data("one".utf8), to: file, replacing: PDFStore.hash(original))
        try store.save(Data("two".utf8), to: file, replacing: first)
        XCTAssertEqual(try Data(contentsOf: file), Data("two".utf8))
        try store.revert(file)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertThrowsError(try store.revert(file))
    }

    func testSaveRefusesAFileChangedElsewhere() throws {
        try Data("corrected".utf8).write(to: file)
        XCTAssertThrowsError(try store.save(Data("mine".utf8), to: file, replacing: PDFStore.hash(original)))
        XCTAssertEqual(try Data(contentsOf: file), Data("corrected".utf8))
    }

    func testReadOnlyFileIsLeftAlone() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        XCTAssertThrowsError(try store.save(Data("mine".utf8), to: file, replacing: PDFStore.hash(original)))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testDraftRoundTripsAndEmptyDraftIsRemoved() throws {
        let draft = Draft(added: [Mark(page: 0, type: "Ink", bounds: [1, 2, 3, 4], color: [1, 0, 0, 1])])
        try store.setDraft(draft, for: "abc")
        XCTAssertEqual(store.draft(for: "abc"), draft)
        try store.setDraft(Draft(), for: "abc")
        XCTAssertNil(store.draft(for: "abc"))
    }

    func testSignatureDetection() {
        XCTAssertTrue(PDFStore.isSigned(Data("<< /Type /Sig /ByteRange [0 1 2 3] >>".utf8)))
        XCTAssertFalse(PDFStore.isSigned(original))
    }
}
