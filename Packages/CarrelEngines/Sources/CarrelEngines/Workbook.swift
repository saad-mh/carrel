// SPDX-License-Identifier: GPL-3.0-only
//
//  Workbook.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// a spreadsheet as plain values, from xlsx or delimited text.
public struct Workbook: Sendable {
    public struct Cell: Sendable {
        public enum Kind: UInt8, Sendable { case number, text, boolean, error }

        public let column: Int32
        public let style: Int32
        public let kind: Kind
        /// as saved. numbers are formatted only when shown.
        public let raw: String

        public init(column: Int, style: Int = 0, kind: Kind = .text, raw: String) {
            self.column = Int32(column)
            self.style = Int32(style)
            self.kind = kind
            self.raw = raw
        }
    }

    public struct Style: Sendable, Equatable {
        public var format = "General"
        public var bold = false, italic = false, wraps = false
        /// six hex digits.
        public var color: String?
        public var fill: String?
        public var alignment: String?
    }

    public struct Area: Sendable, Equatable {
        public var rows: ClosedRange<Int>
        public var columns: ClosedRange<Int>

        public init(rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
            self.rows = rows
            self.columns = columns
        }
    }

    public struct Sheet: Sendable {
        public var name: String
        /// by row number, each row in column order. empty rows cost almost nothing.
        public var rows: [[Cell]] = []
        public var columnCount = 0
        /// in points, only where they differ from the default. zero hides.
        public var widths: [Int: Double] = [:]
        public var heights: [Int: Double] = [:]
        public var defaultWidth = 64.0
        public var defaultHeight = 20.0
        public var merges: [Area] = []
        public var frozenRows = 0
        public var frozenColumns = 0

        public init(name: String) { self.name = name }

        public func cell(row: Int, column: Int) -> Cell? {
            guard rows.indices.contains(row) else { return nil }
            var low = 0, high = rows[row].count
            while low < high {
                let middle = (low + high) / 2
                if Int(rows[row][middle].column) < column { low = middle + 1 } else { high = middle }
            }
            guard low < rows[row].count, Int(rows[row][low].column) == column else { return nil }
            return rows[row][low]
        }

        /// cells may arrive in any order; the last one at a place wins.
        mutating func add(_ cell: Cell, row: Int) {
            while rows.count <= row { rows.append([]) }
            columnCount = max(columnCount, Int(cell.column) + 1)
            if let last = rows[row].last, last.column >= cell.column {
                let at = rows[row].firstIndex { $0.column >= cell.column }!
                if rows[row][at].column == cell.column { rows[row][at] = cell } else { rows[row].insert(cell, at: at) }
            } else {
                rows[row].append(cell)
            }
        }
    }

    public var sheets: [Sheet] = []
    public var styles: [Style] = [Style()]
    /// dates counted from 1904, as old mac files do.
    public var date1904 = false
    /// how many of each unsupported thing were left out.
    public var missing: [String: Int] = [:]
    /// the file held more cells than carrel loads.
    public var truncated = false

    public init() {}

    public func style(_ cell: Cell) -> Style {
        styles.indices.contains(Int(cell.style)) ? styles[Int(cell.style)] : styles[0]
    }

    /// what the cell shows.
    public func text(_ cell: Cell) -> String {
        switch cell.kind {
        case .number:
            guard let value = Double(cell.raw) else { return cell.raw }
            return NumberFormat.string(value, style(cell).format, date1904: date1904)
        case .boolean:
            return cell.raw == "1" ? "TRUE" : "FALSE"
        case .text, .error:
            return cell.raw
        }
    }

    /// "A", "Z", "AA" and on.
    public static func columnName(_ index: Int) -> String {
        var index = index + 1
        var name = ""
        while index > 0 {
            index -= 1
            name = String(UnicodeScalar(UInt8(65 + index % 26))) + name
            index /= 26
        }
        return name
    }

    public static func read(_ url: URL) throws -> Workbook {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= OfficePackage.Limits().file else { throw OfficeError.tooLarge }
        return try parse(Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func parse(_ data: Data) throws -> Workbook {
        // sheets are far bulkier than documents, and are streamed rather than held as trees
        var limits = OfficePackage.Limits()
        limits.entry = 200 << 20
        limits.total = 400 << 20
        var parser = XlsxParser(try OfficePackage(data: data, limits: limits))
        return try parser.workbook()
    }
}
