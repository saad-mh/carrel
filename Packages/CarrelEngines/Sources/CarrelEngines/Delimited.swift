// SPDX-License-Identifier: GPL-3.0-only
//
//  Delimited.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// csv and tsv as a one sheet workbook. every value stays text, so "007" stays "007".
public enum Delimited {
    /// the separator that splits the first line most.
    static func separator(of text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        for character in text.prefix(64 * 1024) {
            if character == "\"" { quoted.toggle() }
            else if !quoted {
                if character.isNewline { break }
                if counts[character] != nil { counts[character]! += 1 }
            }
        }
        // ties go to the comma
        return [",", ";", "\t"].reduce(",") { counts[$1]! > counts[$0]! ? $1 : $0 }
    }

    public static func parse(_ text: String, separator: Character? = nil, name: String) throws -> Workbook {
        let separator = separator ?? Self.separator(of: text)
        var sheet = Workbook.Sheet(name: name)
        var result = Workbook()
        var row: [Workbook.Cell] = []
        var field = ""
        var column = 0, count = 0
        var quoted = false, closing = false

        func endField() {
            if !field.isEmpty, column < 16_384 {
                row.append(.init(column: column, raw: field))
                sheet.columnCount = max(sheet.columnCount, column + 1)
                count += 1
            }
            field = ""
            column += 1
            quoted = false
            closing = false
        }
        func endRow() {
            endField()
            sheet.rows.append(row)
            row = []
            column = 0
        }

        // by scalar, so a carriage return and line feed are seen apart from the text around them
        for scalar in text.unicodeScalars {
            let character = Character(scalar)
            if quoted, !closing {
                if scalar == "\"" { closing = true } else { field.unicodeScalars.append(scalar) }
                continue
            }
            if closing, scalar == "\"" {
                // a doubled quote is one quote
                field.unicodeScalars.append(scalar)
                closing = false
            } else if character == separator {
                endField()
            } else if scalar == "\n" {
                endRow()
                if sheet.rows.count % 1000 == 0 { try Task.checkCancellation() }
                if count >= XlsxParser.cellLimit || sheet.rows.count >= 1_048_576 {
                    result.truncated = true
                    break
                }
            } else if scalar == "\"", field.isEmpty, !quoted {
                quoted = true
            } else if scalar != "\r" {
                field.unicodeScalars.append(scalar)
            }
        }
        if !result.truncated, !field.isEmpty || !row.isEmpty { endRow() }

        // there are no saved widths, so take them from the first rows
        var longest = [Int](repeating: 0, count: sheet.columnCount)
        for cell in sheet.rows.prefix(200).joined() {
            longest[Int(cell.column)] = max(longest[Int(cell.column)], cell.raw.count)
        }
        for (column, length) in longest.enumerated() {
            let width = Double(min(max(length * 7 + 12, 64), 360))
            if width != sheet.defaultWidth { sheet.widths[column] = width }
        }
        result.sheets = [sheet]
        return result
    }
}
