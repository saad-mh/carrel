// SPDX-License-Identifier: GPL-3.0-only
//
//  NoteTests.swift
//  CarrelServicesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class NoteTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func file(_ text: String, _ name: String = "a.md") throws -> URL {
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func open(_ url: URL) throws -> Note { try Note(url: url, directory: folder.appending(path: "app")) }
    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func testSaveWritesTheFile() throws {
        let url = try file("one")
        var note = try open(url)
        XCTAssertTrue(try note.save("two"))
        XCTAssertEqual(try read(url), "two")
        XCTAssertFalse(try note.save("two"))
    }

    func testAnOutsideChangeIsNotOverwrittenAndTheTextSurvives() throws {
        let url = try file("one")
        var note = try open(url)
        _ = try file("theirs")
        XCTAssertThrowsError(try note.save("mine")) { XCTAssertEqual($0 as? Note.Failure, .changedOnDisk) }
        XCTAssertEqual(try read(url), "theirs")
        // after a relaunch the draft comes back, still refusing to overwrite
        var again = try open(url)
        XCTAssertEqual(again.text, "mine")
        XCTAssertThrowsError(try again.save("mine"))
        try again.save("mine", overwriting: true)
        XCTAssertEqual(try read(url), "mine")
        XCTAssertEqual(try open(url).text, "mine")
    }

    func testDiscardTakesTheFile() throws {
        let url = try file("one")
        var note = try open(url)
        _ = try file("theirs")
        XCTAssertThrowsError(try note.save("mine"))
        note.discard()
        XCTAssertEqual(note.text, "theirs")
        XCTAssertEqual(try open(url).text, "theirs")
    }

    func testReloadSeesOutsideChanges() throws {
        let url = try file("one")
        var note = try open(url)
        XCTAssertNil(note.reload())
        _ = try file("two")
        XCTAssertEqual(note.reload(), "two")
    }

    func testEncodingIsKept() throws {
        let url = folder.appending(path: "b.txt")
        try Data([0xEF, 0xBB, 0xBF, 0x61]).write(to: url)
        var note = try open(url)
        try note.save(note.text + "b")
        XCTAssertEqual(try Data(contentsOf: url), Data([0xEF, 0xBB, 0xBF, 0x61, 0x62]))
        try Data([0x63, 0xE9]).write(to: url) // cp1252 é
        _ = note.reload()
        try note.save("é")
        XCTAssertEqual(try Data(contentsOf: url), Data([0xE9]))
    }

    func testNewNotesAreNamedByDateThenByFirstLine() throws {
        let now = Date()
        let first = try Note.create(in: folder, now: now)
        let second = try Note.create(in: folder, now: now)
        XCTAssertNotEqual(first, second)
        var note = try open(first)
        try note.save("\n## Cells: part 1/2\nbody")
        XCTAssertEqual(try note.followTitle()?.lastPathComponent, "Cells  part 1 2.md")
        try note.save("Mitosis")
        XCTAssertEqual(try note.followTitle()?.lastPathComponent, "Mitosis.md")
        XCTAssertNil(try note.followTitle())

        var other = try open(second)
        try other.save("Mitosis")
        XCTAssertEqual(try other.followTitle()?.lastPathComponent, "Mitosis 2.md")
        XCTAssertNil(try other.followTitle())
    }

    func testTitlesAreFreeOfMarkup() {
        XCTAssertEqual(Note.title(of: "![](a.png)\n- [ ] **Read** [the paper](https://a.b)"), "Read the paper")
        XCTAssertEqual(Note.title(of: "> ## `code` title"), "code title")
        XCTAssertNil(Note.title(of: "![](a.png)\n\n---"))
    }

    func testAChosenNameIsLeftAlone() throws {
        var note = try open(try file("# Something else", "lecture.md"))
        XCTAssertNil(try note.followTitle())
    }

    func testImagesAreLinkedRelatively() throws {
        let link = try Note.addImage(Data([1]), ext: "png", root: folder,
                                     note: folder.appending(path: "Notes/a.md"))
        XCTAssertTrue(link.hasPrefix("../assets/image%20"), link)
        let image = folder.appending(path: "Notes").appending(path: link.removingPercentEncoding!)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.standardizedFileURL.path))
    }
}
