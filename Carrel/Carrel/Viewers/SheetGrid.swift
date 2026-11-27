// SPDX-License-Identifier: GPL-3.0-only
//
//  SheetGrid.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelEngines

/// one sheet, drawn a screenful at a time. headers and frozen panes are painted
/// where the scroll view currently is, so one view does for all of them.
/// shortcut: long text is cut at its cell rather than spilling into empty neighbours.
final class SheetGrid: NSView {
    struct Place: Equatable {
        var row: Int
        var column: Int
    }

    private var book = Workbook()
    private(set) var sheet = Workbook.Sheet(name: "")
    /// where each column and row starts, with the far edge last.
    private var lefts: [Double] = [0]
    private var tops: [Double] = [0]
    private var anchor = Place(row: 0, column: 0)
    private(set) var cursor = Place(row: 0, column: 0)
    private var colors: [String: NSColor] = [:]
    private var headerWidth = 40.0
    private let headerHeight = 22.0
    private let size = 12.0

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// pinned headers must repaint on every scroll, which overdraw would smear.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    func show(_ sheet: Workbook.Sheet, of book: Workbook) {
        self.book = book
        self.sheet = sheet
        // at least a screenful, so a small table still reads as a sheet
        let columns = max(sheet.columnCount, sheet.merges.map { $0.columns.upperBound + 1 }.max() ?? 0, 26)
        let rows = max(sheet.rows.count, sheet.merges.map { $0.rows.upperBound + 1 }.max() ?? 0, 50)
        lefts = Self.edges(columns) { sheet.widths[$0] ?? sheet.defaultWidth }
        tops = Self.edges(rows) { sheet.heights[$0] ?? sheet.defaultHeight }
        headerWidth = Double(max(String(rows).count * 8 + 14, 36))
        anchor = Place(row: 0, column: 0)
        cursor = anchor
        setFrameSize(NSSize(width: headerWidth + lefts[columns], height: headerHeight + tops[rows]))
        needsDisplay = true
    }

    private static func edges(_ count: Int, _ length: (Int) -> Double) -> [Double] {
        var edges = [0.0]
        edges.reserveCapacity(count + 1)
        for index in 0..<count { edges.append(edges[index] + length(index)) }
        return edges
    }

    private var rowCount: Int { tops.count - 1 }
    private var columnCount: Int { lefts.count - 1 }

    /// frozen panes that would fill the view are let scroll instead.
    private var frozenColumns: Int {
        let count = min(sheet.frozenColumns, columnCount)
        return lefts[count] < visibleRect.width * 0.7 ? count : 0
    }

    private var frozenRows: Int {
        let count = min(sheet.frozenRows, rowCount)
        return tops[count] < visibleRect.height * 0.7 ? count : 0
    }

    /// the column or row holding a point.
    private static func index(_ edges: [Double], at point: Double) -> Int {
        var low = 0, high = edges.count - 2
        while low < high {
            let middle = (low + high) / 2
            if edges[middle + 1] <= point { low = middle + 1 } else { high = middle }
        }
        return max(low, 0)
    }

    private func rect(_ area: Workbook.Area) -> NSRect {
        let column = area.columns.lowerBound, row = area.rows.lowerBound
        let pinned = visibleRect.origin
        return NSRect(
            x: headerWidth + lefts[column] + (column < frozenColumns ? pinned.x : 0),
            y: headerHeight + tops[row] + (row < frozenRows ? pinned.y : 0),
            width: lefts[min(area.columns.upperBound + 1, columnCount)] - lefts[column],
            height: tops[min(area.rows.upperBound + 1, rowCount)] - tops[row])
    }

    // MARK: - drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        let visible = visibleRect
        let frozenWidth = lefts[frozenColumns], frozenHeight = tops[frozenRows]

        // the scrolling part first, then the frozen strips over it
        for pinnedRows in [false, true] {
            for pinnedColumns in [false, true] {
                if pinnedRows && frozenRows == 0 || pinnedColumns && frozenColumns == 0 { continue }
                let x = visible.minX + headerWidth, y = visible.minY + headerHeight
                let clip = NSRect(
                    x: pinnedColumns ? x : x + frozenWidth, y: pinnedRows ? y : y + frozenHeight,
                    width: pinnedColumns ? frozenWidth : visible.width - headerWidth - frozenWidth,
                    height: pinnedRows ? frozenHeight : visible.height - headerHeight - frozenHeight)
                guard clip.width > 0, clip.height > 0 else { continue }
                let rows = pinnedRows ? 0...frozenRows - 1
                    : span(tops, from: visible.minY + frozenHeight, length: clip.height, first: frozenRows)
                let columns = pinnedColumns ? 0...frozenColumns - 1
                    : span(lefts, from: visible.minX + frozenWidth, length: clip.width, first: frozenColumns)
                NSGraphicsContext.saveGraphicsState()
                clip.clip()
                NSColor.textBackgroundColor.setFill()
                clip.fill()
                draw(Workbook.Area(rows: rows, columns: columns))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        drawHeaders()
        NSColor.secondaryLabelColor.setFill()
        if frozenRows > 0 {
            NSRect(x: visible.minX, y: visible.minY + headerHeight + frozenHeight - 1,
                   width: visible.width, height: 1).fill()
        }
        if frozenColumns > 0 {
            NSRect(x: visible.minX + headerWidth + frozenWidth - 1, y: visible.minY,
                   width: 1, height: visible.height).fill()
        }
    }

    private func span(_ edges: [Double], from start: Double, length: Double, first: Int) -> ClosedRange<Int> {
        let last = edges.count - 2
        let lower = min(max(Self.index(edges, at: start), first), last)
        return lower...max(Self.index(edges, at: start + length), lower)
    }

    private func draw(_ area: Workbook.Area) {
        NSColor.gridColor.setFill()
        for row in area.rows {
            let line = rect(.init(rows: row...row, columns: area.columns))
            NSRect(x: line.minX, y: line.maxY - 1, width: line.width, height: 1).fill()
        }
        for column in area.columns {
            let line = rect(.init(rows: area.rows, columns: column...column))
            NSRect(x: line.maxX - 1, y: line.minY, width: 1, height: line.height).fill()
        }

        for row in area.rows where row < sheet.rows.count && tops[row + 1] > tops[row] {
            let cells = sheet.rows[row]
            var low = 0, high = cells.count
            while low < high {
                let middle = (low + high) / 2
                if Int(cells[middle].column) < area.columns.lowerBound { low = middle + 1 } else { high = middle }
            }
            for cell in cells[low...] {
                let column = Int(cell.column)
                if column > area.columns.upperBound { break }
                let box = rect(.init(rows: row...row, columns: column...column))
                draw(cell, in: NSRect(x: box.minX, y: box.minY, width: box.width - 1, height: box.height - 1))
            }
        }

        // merged cells are painted over whatever lies under them
        for merge in sheet.merges
        where merge.rows.overlaps(area.rows) && merge.columns.overlaps(area.columns) {
            let box = rect(merge)
            let inner = NSRect(x: box.minX, y: box.minY, width: box.width - 1, height: box.height - 1)
            NSColor.textBackgroundColor.setFill()
            inner.fill()
            if let cell = sheet.cell(row: merge.rows.lowerBound, column: merge.columns.lowerBound) {
                draw(cell, in: inner)
            }
        }

        let selected = rect(selection)
        NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
        selected.fill(using: .sourceOver)
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: selected.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 2
        border.stroke()
    }

    private func color(_ hex: String) -> NSColor {
        if let color = colors[hex] { return color }
        let value = Int(hex, radix: 16) ?? 0
        let color = NSColor(srgbRed: Double(value >> 16) / 255, green: Double(value >> 8 & 0xFF) / 255,
                            blue: Double(value & 0xFF) / 255, alpha: 1)
        colors[hex] = color
        return color
    }

    private func draw(_ cell: Workbook.Cell, in box: NSRect) {
        guard box.width > 0, box.height > 0 else { return }
        let style = book.style(cell)
        if let fill = style.fill {
            color(fill).setFill()
            box.fill()
        }
        var text = book.text(cell)
        guard !text.isEmpty, box.width > 6 else { return }
        text = String(text.prefix(1000))
        if !style.wraps { text = text.replacingOccurrences(of: "\n", with: " ") }

        // a filled cell keeps the colours it was designed with, in light or dark
        var ink = style.color.map(color) ?? (style.fill == nil ? .textColor : .black)
        if style.fill == nil, style.color != nil,
           effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            ink = ink.blended(withFraction: 0.45, of: .white) ?? ink
        }
        var font = NSFont.systemFont(ofSize: size, weight: style.bold ? .bold : .regular)
        if style.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = style.wraps ? .byWordWrapping : .byTruncatingTail
        paragraph.alignment = switch style.alignment {
        case "center": .center
        case "right": .right
        case "left": .left
        default: cell.kind == .number ? .right : cell.kind == .text ? .natural : .center
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: ink, .paragraphStyle: paragraph,
        ]
        let room = box.insetBy(dx: 3, dy: 1)
        // a cut off number reads as a different number. plain ones are rounded to fit first
        if cell.kind == .number {
            let fits = { (text: String) in (text as NSString).size(withAttributes: attributes).width <= room.width }
            if !fits(text), style.format == "General", let value = Double(cell.raw) {
                text = (1...9).reversed().lazy.map { String(format: "%.*g", $0, value) }.first(where: fits) ?? text
            }
            if !fits(text) { text = "###" }
        }
        let line = ceil(font.ascender - font.descender + font.leading)
        // short cells sit on the bottom, as spreadsheets do
        let target = style.wraps ? room
            : NSRect(x: room.minX, y: max(room.maxY - line, box.minY), width: room.width, height: line)
        (text as NSString).draw(with: target, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: attributes)
    }

    private func drawHeaders() {
        let visible = visibleRect
        let selected = selection
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        func head(_ box: NSRect, _ title: String, _ chosen: Bool) {
            NSColor.windowBackgroundColor.setFill()
            box.fill()
            if chosen {
                NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
                box.fill(using: .sourceOver)
            }
            NSColor.gridColor.setFill()
            NSRect(x: box.maxX - 1, y: box.minY, width: 1, height: box.height).fill()
            NSRect(x: box.minX, y: box.maxY - 1, width: box.width, height: 1).fill()
            (title as NSString).draw(in: box.insetBy(dx: 0, dy: max((box.height - 14) / 2, 0)),
                                     withAttributes: attributes)
        }
        func strip(_ clip: NSRect, _ draw: () -> Void) {
            guard clip.width > 0, clip.height > 0 else { return }
            NSGraphicsContext.saveGraphicsState()
            clip.clip()
            NSColor.windowBackgroundColor.setFill()
            clip.fill()
            draw()
            NSGraphicsContext.restoreGraphicsState()
        }
        func columns(_ range: ClosedRange<Int>) {
            for column in range where lefts[column + 1] > lefts[column] {
                let box = rect(.init(rows: 0...0, columns: column...column))
                head(NSRect(x: box.minX, y: visible.minY, width: box.width, height: headerHeight),
                     Workbook.columnName(column), selected.columns.contains(column))
            }
        }
        func rows(_ range: ClosedRange<Int>) {
            for row in range where tops[row + 1] > tops[row] {
                let box = rect(.init(rows: row...row, columns: 0...0))
                head(NSRect(x: visible.minX, y: box.minY, width: headerWidth, height: box.height),
                     String(row + 1), selected.rows.contains(row))
            }
        }

        let x = visible.minX + headerWidth, y = visible.minY + headerHeight
        let frozenWidth = lefts[frozenColumns], frozenHeight = tops[frozenRows]
        strip(NSRect(x: x + frozenWidth, y: visible.minY,
                     width: visible.width - headerWidth - frozenWidth, height: headerHeight)) {
            columns(span(lefts, from: visible.minX + frozenWidth, length: visible.width, first: frozenColumns))
        }
        if frozenColumns > 0 {
            strip(NSRect(x: x, y: visible.minY, width: frozenWidth, height: headerHeight)) {
                columns(0...frozenColumns - 1)
            }
        }
        strip(NSRect(x: visible.minX, y: y + frozenHeight,
                     width: headerWidth, height: visible.height - headerHeight - frozenHeight)) {
            rows(span(tops, from: visible.minY + frozenHeight, length: visible.height, first: frozenRows))
        }
        if frozenRows > 0 {
            strip(NSRect(x: visible.minX, y: y, width: headerWidth, height: frozenHeight)) { rows(0...frozenRows - 1) }
        }
        head(NSRect(x: visible.minX, y: visible.minY, width: headerWidth, height: headerHeight), "", false)
    }

    // MARK: - selection

    /// the chosen block, grown to take in any merged cell it touches.
    var selection: Workbook.Area {
        var area = Workbook.Area(
            rows: min(anchor.row, cursor.row)...max(anchor.row, cursor.row),
            columns: min(anchor.column, cursor.column)...max(anchor.column, cursor.column))
        var grew = true
        while grew {
            grew = false
            for merge in sheet.merges
            where merge.rows.overlaps(area.rows) && merge.columns.overlaps(area.columns) {
                let next = Workbook.Area(
                    rows: min(area.rows.lowerBound, merge.rows.lowerBound)
                        ... max(area.rows.upperBound, merge.rows.upperBound),
                    columns: min(area.columns.lowerBound, merge.columns.lowerBound)
                        ... max(area.columns.upperBound, merge.columns.upperBound))
                if next != area {
                    area = next
                    grew = true
                }
            }
        }
        return area
    }

    private func select(from start: Place, to end: Place) {
        let limit = { (place: Place) in
            Place(row: min(max(place.row, 0), self.rowCount - 1),
                  column: min(max(place.column, 0), self.columnCount - 1))
        }
        anchor = limit(start)
        cursor = limit(end)
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    /// selects a cell and brings it out from under the headers and frozen panes.
    func reveal(_ place: Place) {
        select(from: place, to: place)
        scrollToCursor()
    }

    private func scrollToCursor() {
        var box = rect(.init(rows: cursor.row...cursor.row, columns: cursor.column...cursor.column))
        let visible = visibleRect
        // a frozen cell is always in view
        if cursor.column < frozenColumns { box.origin.x = visible.midX; box.size.width = 1 }
        else { box.origin.x -= headerWidth + lefts[frozenColumns]; box.size.width += headerWidth + lefts[frozenColumns] }
        if cursor.row < frozenRows { box.origin.y = visible.midY; box.size.height = 1 }
        else { box.origin.y -= headerHeight + tops[frozenRows]; box.size.height += headerHeight + tops[frozenRows] }
        scrollToVisible(box)
        needsDisplay = true
    }

    /// the cell under a point, and which header the point is on.
    private func place(at point: NSPoint) -> (place: Place, onColumns: Bool, onRows: Bool) {
        let visible = visibleRect
        var x = point.x - visible.minX - headerWidth
        var y = point.y - visible.minY - headerHeight
        let onColumns = y < 0, onRows = x < 0
        if x >= lefts[frozenColumns] { x += visible.minX }
        if y >= tops[frozenRows] { y += visible.minY }
        return (Place(row: Self.index(tops, at: y), column: Self.index(lefts, at: x)), onColumns, onRows)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let hit = place(at: convert(event.locationInWindow, from: nil))
        let extending = event.modifierFlags.contains(.shift)
        var start = extending ? anchor : hit.place
        var end = hit.place
        // a header takes its whole column or row; the corner takes everything
        if hit.onColumns {
            start.row = 0
            end.row = rowCount - 1
        }
        if hit.onRows {
            start.column = 0
            end.column = columnCount - 1
        }
        select(from: start, to: end)
    }

    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let hit = place(at: convert(event.locationInWindow, from: nil))
        var end = hit.place
        if anchor.row == 0, cursor.row == rowCount - 1 { end.row = cursor.row }
        if anchor.column == 0, cursor.column == columnCount - 1 { end.column = cursor.column }
        select(from: anchor, to: end)
    }

    // MARK: - keys and commands

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    private func move(rows: Int = 0, columns: Int = 0, extending: Bool = false) {
        let current = selection
        var next = cursor
        // step over a merged cell rather than into it
        if rows > 0 { next.row = current.rows.upperBound + rows }
        else if rows < 0 { next.row = current.rows.lowerBound + rows }
        if columns > 0 { next.column = current.columns.upperBound + columns }
        else if columns < 0 { next.column = current.columns.lowerBound + columns }
        if extending {
            next = Place(row: cursor.row + rows, column: cursor.column + columns)
        }
        select(from: extending ? anchor : next, to: next)
        scrollToCursor()
    }

    override func moveUp(_ sender: Any?) { move(rows: -1) }
    override func moveDown(_ sender: Any?) { move(rows: 1) }
    override func moveLeft(_ sender: Any?) { move(columns: -1) }
    override func moveRight(_ sender: Any?) { move(columns: 1) }
    override func moveUpAndModifySelection(_ sender: Any?) { move(rows: -1, extending: true) }
    override func moveDownAndModifySelection(_ sender: Any?) { move(rows: 1, extending: true) }
    override func moveLeftAndModifySelection(_ sender: Any?) { move(columns: -1, extending: true) }
    override func moveRightAndModifySelection(_ sender: Any?) { move(columns: 1, extending: true) }
    override func scrollPageUp(_ sender: Any?) { enclosingScrollView?.pageUp(sender) }
    override func scrollPageDown(_ sender: Any?) { enclosingScrollView?.pageDown(sender) }

    @objc override func selectAll(_ sender: Any?) {
        select(from: Place(row: 0, column: 0), to: Place(row: rowCount - 1, column: columnCount - 1))
    }

    /// tab separated, which other spreadsheets paste back into cells.
    @objc func copy(_ sender: Any?) {
        let area = selection
        // nothing past the last used cell is worth copying
        let lastRow = min(area.rows.upperBound, max(sheet.rows.count - 1, area.rows.lowerBound))
        let lastColumn = min(area.columns.upperBound, max(sheet.columnCount - 1, area.columns.lowerBound))
        var lines: [String] = []
        for row in area.rows.lowerBound...lastRow where tops[row + 1] > tops[row] {
            var fields: [String] = []
            for column in area.columns.lowerBound...lastColumn where lefts[column + 1] > lefts[column] {
                var text = sheet.cell(row: row, column: column).map(book.text) ?? ""
                if text.contains(where: { $0 == "\t" || $0.isNewline || $0 == "\"" }) {
                    text = "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                fields.append(text)
            }
            lines.append(fields.joined(separator: "\t"))
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // MARK: - accessibility

    // shortcut: voiceover hears the chosen cell, not a navigable table
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Sheet \(sheet.name)" }

    override func accessibilityValue() -> Any? {
        let text = sheet.cell(row: cursor.row, column: cursor.column).map(book.text) ?? "empty"
        return "\(Workbook.columnName(cursor.column))\(cursor.row + 1), \(text)"
    }
}
