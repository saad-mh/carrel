// SPDX-License-Identifier: GPL-3.0-only
//
//  PptxColors.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// the theme's colours and fonts, and the master's names for them.
struct PptxTheme {
    var colors: [String: Pptx.Color] = [:]
    var map: [String: String] = ["bg1": "lt1", "tx1": "dk1", "bg2": "lt2", "tx2": "dk2"]
    var majorFont: String?, minorFont: String?
    /// the theme's background fills, which a slide may pick by number.
    var backgrounds: [XMLNode] = []

    init() {}

    init(_ theme: XMLNode?) {
        for node in theme?.find("clrScheme")?.children ?? [] {
            if let value = node.children.first, let color = color(value) { colors[node.name] = color }
        }
        majorFont = theme?.find("majorFont")?.child("latin")?["typeface"]
        minorFont = theme?.find("minorFont")?.child("latin")?["typeface"]
        backgrounds = theme?.find("bgFillStyleLst")?.children ?? []
    }

    func font(_ name: String?) -> String? {
        guard let name, !name.isEmpty else { return nil }
        if name.hasPrefix("+mj") { return majorFont }
        if name.hasPrefix("+mn") { return minorFont }
        return name
    }

    private static let names = ["srgbClr", "schemeClr", "sysClr", "prstClr", "scrgbClr"]

    /// the colour among a node's children. placeholder is what "phClr" stands for.
    func color(in node: XMLNode?, placeholder: Pptx.Color? = nil) -> Pptx.Color? {
        node?.children.first { Self.names.contains($0.name) }.flatMap { color($0, placeholder: placeholder) }
    }

    private func color(_ node: XMLNode, placeholder: Pptx.Color? = nil) -> Pptx.Color? {
        var color: Pptx.Color?
        switch node.name {
        case "srgbClr": color = node["val"].flatMap(Self.hex)
        case "sysClr": color = node["lastClr"].flatMap(Self.hex)
        case "schemeClr":
            let name = node["val"] ?? ""
            color = name == "phClr" ? placeholder : colors[map[name] ?? name]
        case "scrgbClr":
            func part(_ key: String) -> Double { (PptxParser.number(node[key]) ?? 0) / 100_000 }
            color = .init(red: part("r"), green: part("g"), blue: part("b"))
        case "prstClr":
            color = ["black": "000000", "white": "FFFFFF", "red": "FF0000", "green": "008000",
                     "blue": "0000FF", "yellow": "FFFF00", "gray": "808080"][node["val"] ?? ""].flatMap(Self.hex)
        default: break
        }
        guard var color else { return nil }
        for change in node.children {
            guard let value = PptxParser.number(change["val"]).map({ $0 / 100_000 }) else { continue }
            switch change.name {
            case "alpha": color.alpha = value
            case "tint": color = Self.map(color) { 1 - (1 - $0) * value }
            case "shade": color = Self.map(color) { $0 * value }
            case "lumMod": color = Self.luminance(color) { $0 * value }
            case "lumOff": color = Self.luminance(color) { $0 + value }
            default: break
            }
        }
        return color
    }

    private static func hex(_ value: String) -> Pptx.Color? {
        guard value.count == 6, let number = Int(value, radix: 16) else { return nil }
        return .init(red: Double(number >> 16 & 0xFF) / 255, green: Double(number >> 8 & 0xFF) / 255,
                     blue: Double(number & 0xFF) / 255)
    }

    private static func map(_ color: Pptx.Color, _ change: (Double) -> Double) -> Pptx.Color {
        func clamp(_ value: Double) -> Double { min(max(change(value), 0), 1) }
        return .init(red: clamp(color.red), green: clamp(color.green), blue: clamp(color.blue), alpha: color.alpha)
    }

    /// changes lightness while keeping the hue, as office does.
    private static func luminance(_ color: Pptx.Color, _ change: (Double) -> Double) -> Pptx.Color {
        let high = max(color.red, color.green, color.blue), low = min(color.red, color.green, color.blue)
        let old = (high + low) / 2
        let new = min(max(change(old), 0), 1)
        let spread = 1 - abs(2 * old - 1)
        let ratio = spread > 0 ? (1 - abs(2 * new - 1)) / spread : 0
        func part(_ value: Double) -> Double { min(max(new + (value - old) * ratio, 0), 1) }
        return .init(red: part(color.red), green: part(color.green), blue: part(color.blue), alpha: color.alpha)
    }
}
