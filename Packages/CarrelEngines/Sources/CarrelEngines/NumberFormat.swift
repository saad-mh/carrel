// SPDX-License-Identifier: GPL-3.0-only
//
//  NumberFormat.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// excel's format codes, as far as showing a saved value needs them.
/// shortcut: english month names and separators; fractions and conditions fall back to general.
enum NumberFormat {
    /// codes that files refer to by number without spelling out.
    static let builtIn: [Int: String] = [
        1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 5: "$#,##0;-$#,##0", 6: "$#,##0;-$#,##0",
        7: "$#,##0.00;-$#,##0.00", 8: "$#,##0.00;-$#,##0.00", 9: "0%", 10: "0.00%", 11: "0.00E+00",
        14: "m/d/yyyy", 15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy", 18: "h:mm AM/PM", 19: "h:mm:ss AM/PM",
        20: "h:mm", 21: "h:mm:ss", 22: "m/d/yyyy h:mm", 37: "#,##0;(#,##0)", 38: "#,##0;(#,##0)",
        39: "#,##0.00;(#,##0.00)", 40: "#,##0.00;(#,##0.00)", 41: "#,##0", 42: "$#,##0",
        43: "#,##0.00", 44: "$#,##0.00", 45: "mm:ss", 46: "[h]:mm:ss", 47: "mm:ss.0", 48: "0.0E+0", 49: "@",
    ]

    private enum Token: Equatable {
        case literal(String)
        /// a run of one date letter, such as yyyy or mm.
        case date(Character, Int)
        case elapsed(Character, Int)
        case meridiem(Bool)
        case digit(Character)
        case point, comma, percent, exponent(Bool), text, slash
    }

    static func string(_ value: Double, _ code: String, date1904: Bool = false) -> String {
        guard value.isFinite else { return general(value) }
        if code.caseInsensitiveCompare("General") == .orderedSame || code == "@" { return general(value) }
        let sections = split(code)
        var index = 0
        if value < 0, sections.count > 1 { index = 1 }
        if value == 0, sections.count > 2 { index = 2 }
        let section = sections[index]
        if section.caseInsensitiveCompare("General") == .orderedSame { return general(value) }
        let tokens = tokens(section)
        if tokens.contains(where: isDate) {
            return date(value, tokens, date1904: date1904) ?? general(value)
        }
        // a section for negatives writes its own sign
        let signed = value < 0 && index == 0
        return number(abs(value), tokens, negative: signed) ?? general(value)
    }

    static func general(_ value: Double) -> String {
        guard value.isFinite else { return String(value) }
        if value == value.rounded(), abs(value) < 1e11 { return String(Int(value)) }
        var text = String(format: "%.10g", value)
        if let e = text.firstIndex(of: "e") { text.replaceSubrange(e...e, with: "E") }
        return text
    }

    private static func split(_ code: String) -> [String] {
        var sections = [""]
        var quoted = false, escaped = false
        for character in code {
            if escaped { escaped = false }
            else if character == "\\" { escaped = true }
            else if character == "\"" { quoted.toggle() }
            else if character == ";", !quoted {
                sections.append("")
                continue
            }
            sections[sections.count - 1].append(character)
        }
        return sections
    }

    private static func tokens(_ section: String) -> [Token] {
        let characters = Array(section)
        var tokens: [Token] = []
        var at = 0
        func matches(_ word: String) -> Bool {
            at + word.count <= characters.count
                && String(characters[at..<at + word.count]).caseInsensitiveCompare(word) == .orderedSame
        }
        func run(_ letter: Character) -> Int {
            var count = 0
            while at < characters.count, characters[at].lowercased() == String(letter) {
                at += 1
                count += 1
            }
            return count
        }
        while at < characters.count {
            let character = characters[at]
            let lower = Character(character.lowercased())
            if matches("AM/PM") {
                tokens.append(.meridiem(false))
                at += 5
                continue
            }
            if matches("A/P") {
                tokens.append(.meridiem(true))
                at += 3
                continue
            }
            if "ymdhs".contains(lower) {
                tokens.append(.date(lower, run(lower)))
                continue
            }
            at += 1
            switch character {
            case "\"":
                var text = ""
                while at < characters.count, characters[at] != "\"" {
                    text.append(characters[at])
                    at += 1
                }
                at += 1
                tokens.append(.literal(text))
            case "\\":
                if at < characters.count { tokens.append(.literal(String(characters[at]))) }
                at += 1
            case "_":
                // padding the width of the next character
                tokens.append(.literal(" "))
                at += 1
            case "*":
                at += 1
            case "[":
                var text = ""
                while at < characters.count, characters[at] != "]" {
                    text.append(characters[at])
                    at += 1
                }
                at += 1
                if text.hasPrefix("$") {
                    // a currency symbol and its locale, such as [$€-407]
                    tokens.append(.literal(String(text.dropFirst().prefix { $0 != "-" })))
                } else if let first = text.lowercased().first, "hms".contains(first),
                          text.lowercased().allSatisfy({ $0 == first }) {
                    tokens.append(.elapsed(first, text.count))
                }
            case "0", "#", "?": tokens.append(.digit(character))
            case ".": tokens.append(.point)
            case ",": tokens.append(.comma)
            case "%": tokens.append(.percent)
            case "@": tokens.append(.text)
            case "/": tokens.append(.slash)
            case "E", "e":
                if at < characters.count, "+-".contains(characters[at]) {
                    tokens.append(.exponent(characters[at] == "+"))
                    at += 1
                } else {
                    tokens.append(.literal(String(character)))
                }
            default:
                tokens.append(.literal(String(character)))
            }
        }
        return tokens
    }

    private static func isDate(_ token: Token) -> Bool {
        switch token {
        case .date, .elapsed, .meridiem: true
        default: false
        }
    }

    private static func number(_ value: Double, _ tokens: [Token], negative: Bool) -> String? {
        let isDigit = { (token: Token) in if case .digit = token { true } else { false } }
        guard let first = tokens.firstIndex(where: isDigit) else {
            // only words, as in a format that shows zero as a dash
            if tokens.contains(.slash) { return nil }
            return (negative ? "-" : "") + tokens.map { literal($0) }.joined()
        }
        let last = tokens.lastIndex(where: isDigit)!
        // a slash between digits is a fraction
        if tokens[first...last].contains(.slash) { return nil }

        var value = value
        var decimals = 0, required = 0, whole = 0, exponentDigits = 0
        var seenPoint = false, grouped = false
        var exponent: Bool?
        for (index, token) in tokens.enumerated() {
            switch token {
            case .digit(let mark):
                if exponent != nil {
                    exponentDigits += 1
                } else if seenPoint {
                    decimals += 1
                    if mark == "0" { required = decimals }
                } else if mark == "0" {
                    whole += 1
                }
            case .point: seenPoint = true
            case .percent: value *= 100
            case .exponent(let plus): exponent = plus
            case .comma:
                // between digits it groups; after the last it divides by a thousand
                if index > first, index < last { grouped = true }
                else if index > last { value /= 1000 }
            default: break
            }
        }
        decimals = min(decimals, 15)

        var power = 0
        if exponent != nil, value != 0 {
            power = Int(floor(log10(value)))
            value /= pow(10, Double(power))
        }
        var digits = String(format: "%.*f", decimals, value)
        var fraction = ""
        if let point = digits.firstIndex(of: ".") {
            fraction = String(digits[digits.index(after: point)...])
            digits = String(digits[..<point])
        }
        while fraction.count > required, fraction.hasSuffix("0") { fraction.removeLast() }
        if digits == "0", whole == 0 { digits = "" }
        while digits.count < whole { digits = "0" + digits }
        if grouped {
            var at = digits.count - 3
            while at > 0 {
                digits.insert(",", at: digits.index(digits.startIndex, offsetBy: at))
                at -= 3
            }
        }
        var result = digits + (fraction.isEmpty ? "" : "." + fraction)
        if let plus = exponent {
            let size = String(abs(power))
            result += "E" + (power < 0 ? "-" : plus ? "+" : "")
                + String(repeating: "0", count: max(exponentDigits - size.count, 0)) + size
        }

        var end = last
        while end + 1 < tokens.count, tokens[end + 1] == .comma { end += 1 }
        let before = tokens[..<first].filter { $0 != .point }.map { literal($0) }.joined()
        let after = tokens[(end + 1)...].filter { $0 != .point }.map { literal($0) }.joined()
        let sign = negative && result.contains { "123456789".contains($0) } ? "-" : ""
        return sign + before + result + after
    }

    private static func literal(_ token: Token) -> String {
        switch token {
        case .literal(let text): text
        case .percent: "%"
        case .slash: "/"
        case .comma: ","
        case .point: "."
        default: ""
        }
    }

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August",
                                 "September", "October", "November", "December"]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// nil for values excel can't show as a date either.
    private static func date(_ value: Double, _ tokens: [Token], date1904: Bool) -> String? {
        guard value >= 0, value < 2_958_466 else { return nil }
        // tenths of a second are the finest shown
        let shownTenths = tokens.contains(.point)
        let scale = shownTenths ? 10.0 : 1.0
        let ticks = (value * 86_400 * scale).rounded()
        let seconds = Int(ticks / scale)
        let tenth = Int(ticks) % 10
        let days = seconds / 86_400
        let time = seconds % 86_400

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // the 1900 system counts a 29 february 1900 that never was, so early days sit one later
        let epoch = date1904 ? DateComponents(year: 1904, month: 1, day: 1)
            : DateComponents(year: 1899, month: 12, day: days < 60 ? 31 : 30)
        guard let start = calendar.date(from: epoch),
              let day = calendar.date(byAdding: .day, value: days, to: start) else { return nil }
        var parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
        if !date1904, days == 60 { (parts.month, parts.day) = (2, 29) }

        let twelve = tokens.contains { if case .meridiem = $0 { true } else { false } }
        let pad = { (number: Int, width: Int) in String(format: "%0*d", min(width, 2), number) }

        var result = ""
        var afterPoint = false
        for (index, token) in tokens.enumerated() {
            switch token {
            case .date("y", let count):
                result += count > 2 ? String(parts.year!) : pad(parts.year! % 100, 2)
            case .date("m", let count):
                // m means minutes beside hours or seconds
                let neighbours = [tokens[..<index].last(where: isDate), tokens[(index + 1)...].first(where: isDate)]
                let minutes = count < 3 && zip(neighbours, ["h", "s"]).contains { token, letter in
                    switch token {
                    case .date(let other, _), .elapsed(let other, _): String(other) == letter
                    default: false
                    }
                }
                if minutes { result += pad(time / 60 % 60, count) }
                else if count < 3 { result += pad(parts.month!, count) }
                else {
                    let name = months[parts.month! - 1]
                    result += count == 3 ? String(name.prefix(3)) : count == 4 ? name : String(name.prefix(1))
                }
            case .date("d", let count):
                if count < 3 { result += pad(parts.day!, count) }
                else {
                    let name = weekdays[parts.weekday! - 1]
                    result += count == 3 ? String(name.prefix(3)) : name
                }
            case .date("h", let count):
                let hour = time / 3600
                result += pad(twelve ? (hour + 11) % 12 + 1 : hour, count)
            case .date("s", let count):
                result += pad(time % 60, count)
            case .elapsed(let letter, let count):
                result += pad(letter == "h" ? seconds / 3600 : letter == "m" ? seconds / 60 : seconds, count)
            case .meridiem(let short):
                result += time < 43_200 ? (short ? "A" : "AM") : (short ? "P" : "PM")
            case .point:
                result += "."
                afterPoint = true
            case .digit:
                if afterPoint { result += String(tenth) }
                afterPoint = false
            default:
                result += literal(token)
            }
        }
        return result
    }
}
