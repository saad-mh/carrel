// SPDX-License-Identifier: GPL-3.0-only
//
//  VaultIndex.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation
import SQLite3

/// `vault-index.sqlite3`: the last scan of each folder, so search works before the next one ends.
/// it can always be rebuilt, so a damaged one is deleted and every failure is quiet.
public final class VaultIndex {
    private let url: URL
    private var db: OpaquePointer?

    public init(url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !open() {
            sqlite3_close(db)
            try? FileManager.default.removeItem(at: url)
            _ = open()
        }
    }

    deinit { sqlite3_close(db) }

    private func open() -> Bool {
        sqlite3_open(url.path, &db) == SQLITE_OK
            && run("CREATE TABLE IF NOT EXISTS files (root TEXT NOT NULL, path TEXT NOT NULL)")
            && run("CREATE INDEX IF NOT EXISTS files_root ON files (root)")
    }

    /// in the order they were stored.
    public func files(in root: String) -> [String] {
        var found: [String] = []
        _ = run("SELECT path FROM files WHERE root = ? ORDER BY rowid", [root]) { row in
            if let text = sqlite3_column_text(row, 0) { found.append(String(cString: text)) }
        }
        return found
    }

    public func replace(_ root: String, with paths: [String]) {
        guard run("BEGIN") else { return }
        var ok = run("DELETE FROM files WHERE root = ?", [root])
        var insert: OpaquePointer?
        ok = ok && sqlite3_prepare_v2(db, "INSERT INTO files VALUES (?, ?)", -1, &insert, nil) == SQLITE_OK
        for path in paths where ok {
            bind(insert, [root, path])
            ok = sqlite3_step(insert) == SQLITE_DONE
            sqlite3_reset(insert)
        }
        sqlite3_finalize(insert)
        _ = run(ok ? "COMMIT" : "ROLLBACK")
    }

    private func bind(_ statement: OpaquePointer?, _ values: [String]) {
        // SQLITE_TRANSIENT: sqlite copies the text before swift frees it
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, copy)
        }
    }

    private func run(_ sql: String, _ values: [String] = [], row: (OpaquePointer?) -> Void = { _ in }) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        bind(statement, values)
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return true
            default: return false
            }
        }
    }
}
