// SPDX-License-Identifier: GPL-3.0-only
//
//  MarkdownEdit.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// what the toolbar does to the text: one replacement and where the selection ends up.
public struct MarkdownEdit: Equatable, Sendable {
    public var range: NSRange
    public var text: String
    public var selection: NSRange

    /// puts `marker` around the selection, or takes it away if it is already there.
    public static func wrap(_ string: String, _ selection: NSRange, _ marker: String) -> MarkdownEdit {
        let all = string as NSString
        let length = (marker as NSString).length
        let inner = all.substring(with: selection)
        let outer = NSRange(location: selection.location - length, length: selection.length + 2 * length)
        var wrapped = outer.location >= 0 && NSMaxRange(outer) <= all.length
            && all.substring(with: outer) == marker + inner + marker
        // one star beside the selection may be half of a bold pair, which italic leaves alone
        if wrapped && marker == "*" {
            let stars = all.substring(to: selection.location).reversed().prefix { $0 == "*" }.count
            wrapped = stars % 2 == 1
        }
        if wrapped {
            return MarkdownEdit(range: outer, text: inner,
                                selection: NSRange(location: outer.location, length: selection.length))
        }
        return MarkdownEdit(range: selection, text: marker + inner + marker,
                            selection: NSRange(location: selection.location + length, length: selection.length))
    }

    public enum Prefix: String, CaseIterable, Sendable {
        case heading = "# ", bullet = "- ", number = "1. ", task = "- [ ] ", quote = "> "
    }

    /// marks every selected line, or unmarks them when all are already marked.
    public static func prefix(_ string: String, _ selection: NSRange, _ prefix: Prefix) -> MarkdownEdit {
        let all = string as NSString
        let range = all.lineRange(for: selection)
        var lines = all.substring(with: range).components(separatedBy: "\n")
        let trailing = lines.count > 1 && lines.last == ""
        if trailing { lines.removeLast() }
        func has(_ line: String) -> Bool {
            switch prefix {
            case .number: line.prefixMatch(of: #/\d+\. /#) != nil
            case .bullet: line.hasPrefix(prefix.rawValue) && !line.hasPrefix(Prefix.task.rawValue)
            default: line.hasPrefix(prefix.rawValue)
            }
        }
        let remove = lines.allSatisfy(has)
        for index in lines.indices {
            let line = lines[index]
            if remove {
                lines[index] = prefix == .number
                    ? line.replacing(#/^\d+\. /#, with: "") : String(line.dropFirst(prefix.rawValue.count))
            } else {
                // one kind of marker at a time
                let bare = line.replacing(#/^(- \[[ xX]\] |- |\d+\. |#{1,6} |> )/#, with: "")
                lines[index] = (prefix == .number ? "\(index + 1). " : prefix.rawValue) + bare
            }
        }
        let body = lines.joined(separator: "\n")
        let text = body + (trailing ? "\n" : "")
        let end = range.location + (body as NSString).length
        // a lone cursor lands at the end of its line, ready to type
        let selected = selection.length == 0
            ? NSRange(location: end, length: 0)
            : NSRange(location: range.location, length: (body as NSString).length)
        return MarkdownEdit(range: range, text: text, selection: selected)
    }

    /// `[selection](url)`, leaving the cursor wherever something is still missing.
    public static func link(_ string: String, _ selection: NSRange, url: String = "") -> MarkdownEdit {
        let label = (string as NSString).substring(with: selection)
        let text = "[\(label)](\(url))"
        let start = selection.location
        let cursor = label.isEmpty ? start + 1
            : url.isEmpty ? start + selection.length + 3
            : start + (text as NSString).length
        return MarkdownEdit(range: selection, text: text, selection: NSRange(location: cursor, length: 0))
    }
}
