// SPDX-License-Identifier: GPL-3.0-only
//
//  PptxParser.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import CoreGraphics
import Foundation

struct PptxParser {
    private typealias Relations = [String: OfficePackage.Relation]

    /// a slide, layout or master, with what it points to.
    private struct Part {
        var root: XMLNode
        var relations: Relations
        var name: String

        func related(_ type: String) -> String? {
            relations.values.first { $0.type == type && !$0.external }?.target
        }
    }

    /// everything a shape needs from the slide around it.
    private struct Context {
        var layout: Part?, master: Part?
        var theme: PptxTheme
        var number: Int
    }

    /// maps a group's inner coordinates onto the slide.
    private struct Space {
        var scaleX = 1.0, scaleY = 1.0, x = 0.0, y = 0.0
        /// turns of the enclosing groups, innermost first.
        var turns: [(center: CGPoint, degrees: Double)] = []

        func apply(_ frame: CGRect) -> (CGRect, Double) {
            var frame = CGRect(x: x + frame.minX * scaleX, y: y + frame.minY * scaleY,
                               width: frame.width * scaleX, height: frame.height * scaleY)
            var rotation = 0.0
            for turn in turns {
                let angle = turn.degrees * .pi / 180
                let dx = frame.midX - turn.center.x, dy = frame.midY - turn.center.y
                frame.origin = CGPoint(x: turn.center.x + dx * cos(angle) - dy * sin(angle) - frame.width / 2,
                                       y: turn.center.y + dx * sin(angle) + dy * cos(angle) - frame.height / 2)
                rotation += turn.degrees
            }
            return (frame, rotation)
        }
    }

    private let package: OfficePackage
    private var parts: [String: Part] = [:]
    private var images: [String: Data] = [:]
    private var defaultStyle: XMLNode?
    private var result = Pptx()
    /// a master's shapes repeat on every slide, so the whole deck is bounded.
    private var shapeBudget = 200_000

    init(_ package: OfficePackage) {
        self.package = package
    }

    // MARK: - numbers

    /// nil for anything that is not a sensible number, as files may hold "nan" or worse.
    static func number(_ value: String?) -> Double? {
        guard let value, let number = Double(value), number.isFinite, abs(number) < 1e12 else { return nil }
        return number
    }

    /// english metric units to points.
    static func points(_ value: String?) -> Double? { number(value).map { $0 / 12700 } }
    static func fraction(_ value: String?) -> Double? { number(value).map { $0 / 100_000 } }
    private static func degrees(_ value: String?) -> Double? { number(value).map { $0 / 60000 } }

    // MARK: - parts

    private mutating func part(_ name: String?) throws -> Part? {
        guard let name else { return nil }
        if let known = parts[name] { return known }
        guard let data = try package.part(name) else { return nil }
        let part = Part(root: try XMLNode.parse(data), relations: try package.relationships(of: name), name: name)
        parts[name] = part
        return part
    }

    mutating func presentation() throws -> Pptx {
        let root = try package.relationships(of: "")
        let main = root.values.first { $0.type == "officeDocument" }?.target ?? "ppt/presentation.xml"
        guard let presentation = try part(main), let list = presentation.root.child("sldIdLst") else {
            throw OfficeError.notOffice
        }
        if let size = presentation.root.child("sldSz"),
           let width = Self.points(size["cx"]), let height = Self.points(size["cy"]), width >= 1, height >= 1 {
            result.width = width
            result.height = height
        }
        defaultStyle = presentation.root.child("defaultTextStyle")

        let ids = list.all("sldId")
        guard ids.count <= 2000 else { throw OfficeError.tooLarge }
        for id in ids {
            try Task.checkCancellation()
            guard let target = id["r:id"].flatMap({ presentation.relations[$0] })?.target,
                  let slide = try part(target) else { continue }
            result.slides.append(try self.slide(slide, number: result.slides.count + 1))
            // layouts and masters stay cached; a slide is not needed again
            parts[target] = nil
        }
        return result
    }

    private mutating func slide(_ slide: Part, number: Int) throws -> Pptx.Slide {
        let layout = try part(slide.related("slideLayout"))
        let master = try part(layout?.related("slideMaster"))
        var theme = PptxTheme(try part(master?.related("theme"))?.root)
        for (key, value) in master?.root.child("clrMap")?.attributes ?? [:] { theme.map[key] = value }
        for node in [layout, slide].compactMap({ $0?.root.child("clrMapOvr")?.child("overrideClrMapping") }) {
            for (key, value) in node.attributes { theme.map[key] = value }
        }
        let context = Context(layout: layout, master: master, theme: theme, number: number)

        var found = Pptx.Slide()
        for part in [slide, layout, master].compactMap({ $0 }) {
            guard let background = part.root.child("cSld")?.child("bg") else { continue }
            if let properties = background.child("bgPr") {
                found.background = try fill(in: properties, part: part, theme: theme)
            } else if let reference = background.child("bgRef") {
                let color = theme.color(in: reference)
                // 1001 and up index the theme's background fills
                let index = (Int(reference["idx"] ?? "") ?? 0) - 1001
                let style = theme.backgrounds.indices.contains(index) ? theme.backgrounds[index] : nil
                let wrapper = XMLNode("bg")
                wrapper.children = [style].compactMap { $0 }
                found.background = try fill(in: wrapper, part: part, theme: theme, placeholder: color)
                    ?? color.map { .solid($0) }
            }
            break
        }

        // what the master and layout draw behind every slide
        let shows = { (part: Part?) in part?.root["showMasterSp"] != "0" }
        if shows(slide) {
            if shows(layout), let master { try tree(master, context, own: false, into: &found.shapes) }
            if let layout { try tree(layout, context, own: false, into: &found.shapes) }
        }
        try tree(slide, context, own: true, into: &found.shapes)

        if let notes = try part(slide.related("notesSlide")) {
            let body = notes.root.child("cSld")?.child("spTree")?.all("sp").first {
                $0.child("nvSpPr")?.find("ph")?["type"] == "body"
            }?.child("txBody")
            found.notes = (body?.all("p") ?? []).map { paragraph in
                paragraph.children.map { $0.name == "br" ? "\n" : $0.child("t")?.text ?? "" }.joined()
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            parts[notes.name] = nil
        }
        return found
    }

    // MARK: - shapes

    private mutating func tree(_ part: Part, _ context: Context, own: Bool,
                               into shapes: inout [Pptx.Shape]) throws {
        guard let tree = part.root.child("cSld")?.child("spTree") else { return }
        try walk(tree, part, context, own: own, space: Space(), into: &shapes)
    }

    private mutating func walk(_ node: XMLNode, _ part: Part, _ context: Context, own: Bool, space: Space,
                               into shapes: inout [Pptx.Shape]) throws {
        for child in node.children {
            let identity = child.children.first { $0.name.hasPrefix("nv") }
            if identity?.child("cNvPr")?["hidden"] == "1" { continue }
            // placeholders above the slide are only patterns for it
            if !own, identity?.find("ph") != nil { continue }
            switch child.name {
            case "sp", "cxnSp": try add(shape(child, part, context, own: own, space: space), to: &shapes)
            case "pic": try add(picture(child, part, context, space: space), to: &shapes)
            case "graphicFrame": try frame(child, part, context, space: space, into: &shapes)
            case "grpSp":
                try walk(child, part, context, own: own, space: group(child, in: space), into: &shapes)
            case "AlternateContent":
                // the fallback is the plainer drawing of the two
                if let branch = child.child("Fallback") ?? child.child("Choice") {
                    try walk(branch, part, context, own: own, space: space, into: &shapes)
                }
            case "contentPart": result.missing["Ink", default: 0] += 1
            default: break
            }
        }
    }

    private mutating func add(_ shape: Pptx.Shape?, to shapes: inout [Pptx.Shape]) throws {
        guard let shape else { return }
        // decks park things off the slide, which find and copy must not turn up.
        // a turned shape reaches further than its frame says
        let reach = shape.rotation == 0 ? 0 : max(shape.frame.width, shape.frame.height)
        let frame = shape.frame
        guard frame.maxX + reach >= 0, frame.minX - reach <= result.width,
              frame.maxY + reach >= 0, frame.minY - reach <= result.height else { return }
        shapeBudget -= 1
        guard shapeBudget >= 0 else { throw OfficeError.tooLarge }
        shapes.append(shape)
    }

    private func group(_ node: XMLNode, in space: Space) -> Space {
        guard let transform = node.child("grpSpPr")?.child("xfrm"), let box = rect(transform),
              let offset = transform.child("chOff"), let extent = transform.child("chExt") else { return space }
        let width = Self.points(extent["cx"]) ?? 0, height = Self.points(extent["cy"]) ?? 0
        let x = width > 0 ? box.width / width : 1, y = height > 0 ? box.height / height : 1
        var inner = Space()
        inner.scaleX = space.scaleX * x
        inner.scaleY = space.scaleY * y
        inner.x = space.x + (box.minX - (Self.points(offset["x"]) ?? 0) * x) * space.scaleX
        inner.y = space.y + (box.minY - (Self.points(offset["y"]) ?? 0) * y) * space.scaleY
        inner.turns = space.turns
        if let turn = Self.degrees(transform["rot"]), turn != 0 {
            let center = CGPoint(x: space.x + box.midX * space.scaleX, y: space.y + box.midY * space.scaleY)
            inner.turns.insert((center, turn), at: 0)
        }
        // shortcut: a flipped group does not mirror its children; add it if a deck needs it
        return inner
    }

    private func rect(_ transform: XMLNode) -> CGRect? {
        guard let offset = transform.child("off"), let extent = transform.child("ext"),
              let x = Self.points(offset["x"]), let y = Self.points(offset["y"]),
              let width = Self.points(extent["cx"]), let height = Self.points(extent["cy"]) else { return nil }
        return CGRect(x: x, y: y, width: max(width, 0), height: max(height, 0))
    }

    private func place(_ shape: inout Pptx.Shape, _ transform: XMLNode, _ space: Space) -> Bool {
        guard let box = rect(transform) else { return false }
        let (frame, turn) = space.apply(box)
        shape.frame = frame
        shape.rotation = (Self.degrees(transform["rot"]) ?? 0) + turn
        shape.flipH = transform["flipH"] == "1"
        shape.flipV = transform["flipV"] == "1"
        return true
    }

    /// the shape a placeholder takes after, by index and then by kind.
    private func ancestor(of placeholder: XMLNode, in part: Part?) -> XMLNode? {
        let shapes = part?.root.child("cSld")?.child("spTree")?.all("sp") ?? []
        let candidates = shapes.compactMap { shape in
            shape.child("nvSpPr")?.find("ph").map { (shape, $0) }
        }
        if let index = placeholder["idx"], let match = candidates.first(where: { $0.1["idx"] == index }) {
            return match.0
        }
        func kind(_ type: String?) -> String {
            switch type {
            case nil, "obj", "subTitle": "body"
            case "ctrTitle": "title"
            default: type!
            }
        }
        return candidates.first { kind($0.1["type"]) == kind(placeholder["type"]) }?.0
    }

    private mutating func shape(_ node: XMLNode, _ part: Part, _ context: Context, own: Bool,
                                space: Space) throws -> Pptx.Shape? {
        let placeholder = node.child("nvSpPr")?.find("ph")
        var layout: XMLNode?, master: XMLNode?
        if let placeholder {
            layout = ancestor(of: placeholder, in: context.layout)
            // the master is matched by kind, which the layout may be the one to name
            let named = layout?.child("nvSpPr")?.find("ph") ?? placeholder
            let kind = XMLNode("ph", ["type": placeholder["type"] ?? named["type"] ?? "body"])
            master = ancestor(of: kind, in: context.master)
        }
        // weakest first
        let chain = [(master, context.master), (layout, context.layout), (node, part)]
            .compactMap { pair in pair.0.flatMap { node in pair.1.map { (node, $0) } } }

        var shape = Pptx.Shape()
        guard let transform = chain.reversed().lazy.compactMap({ $0.0.child("spPr")?.child("xfrm") }).first,
              place(&shape, transform, placeholder == nil ? space : Space()) else { return nil }

        let theme = context.theme
        let style = node.child("style")
        var fillFound = false, lineNodes: [XMLNode] = []
        for (node, part) in chain {
            guard let properties = node.child("spPr") else { continue }
            if let geometry = geometry(properties) { shape.geometry = geometry }
            if properties.children.contains(where: { Self.fills.contains($0.name) }) {
                shape.fill = try fill(in: properties, part: part, theme: theme)
                fillFound = true
            }
            if let line = properties.child("ln") { lineNodes.append(line) }
        }
        if !fillFound, let reference = style?.child("fillRef"), reference["idx"] != "0" {
            shape.fill = theme.color(in: reference).map { .solid($0) }
        }
        shape.line = line(lineNodes, reference: style?.child("lnRef"), theme: theme)

        if let body = node.child("txBody") {
            let type = placeholder.map { $0["type"] ?? layout?.child("nvSpPr")?.find("ph")?["type"] ?? "body" }
            let styles = context.master?.root.child("txStyles")
            var lists: [XMLNode?]
            switch type {
            case "title", "ctrTitle": lists = [styles?.child("titleStyle")]
            case "body", "subTitle", "obj": lists = [styles?.child("bodyStyle")]
            case nil: lists = [defaultStyle, styles?.child("otherStyle")]
            default: lists = [styles?.child("otherStyle")]
            }
            lists += [master, layout].map { $0?.child("txBody")?.child("lstStyle") }
            let bodies = chain.compactMap { $0.0.child("txBody")?.child("bodyPr") }
            var theme = theme
            if type == "title" || type == "ctrTitle" { theme.minorFont = theme.majorFont }
            shape.text = text(body, bodies: bodies, styles: lists.compactMap { $0 }, theme: theme,
                              fontColor: theme.color(in: style?.child("fontRef")), number: context.number)
        }
        return shape.fill == nil && shape.line == nil && shape.text == nil ? nil : shape
    }

    private mutating func picture(_ node: XMLNode, _ part: Part, _ context: Context,
                                  space: Space) throws -> Pptx.Shape? {
        var shape = Pptx.Shape()
        let placeholder = node.child("nvPicPr")?.find("ph")
        let inherited = placeholder.flatMap { ancestor(of: $0, in: context.layout) }
        guard let transform = node.child("spPr")?.child("xfrm") ?? inherited?.child("spPr")?.child("xfrm"),
              place(&shape, transform, space) else { return nil }
        if let properties = node.child("spPr") {
            shape.geometry = geometry(properties) ?? shape.geometry
            shape.line = line([properties.child("ln")].compactMap { $0 }, reference: nil, theme: context.theme)
        }
        let media = node.child("nvPicPr")?.child("nvPr")
        if media?.child("videoFile") != nil || media?.child("audioFile") != nil {
            result.missing[media?.child("videoFile") != nil ? "Video" : "Audio", default: 0] += 1
        }
        shape.picture = try node.child("blipFill").flatMap { try image($0, part: part) }
        if shape.picture == nil { return placeholderBox("Image", frame: shape.frame) }
        return shape
    }

    private mutating func image(_ fill: XMLNode, part: Part) throws -> Pptx.Picture? {
        guard let blip = fill.child("blip"), let id = blip["embed"], let relation = part.relations[id],
              !relation.external else { return nil }
        let name = relation.target
        guard let data = try images[name] ?? package.part(name) else { return nil }
        // kept even if undrawable, so a logo on every slide is read once
        images[name] = data
        // only what the system can decode: png, jpeg, gif, tiff and bmp
        let signatures: [[UInt8]] = [[0x89, 0x50, 0x4E, 0x47], [0xFF, 0xD8, 0xFF], Array("GIF8".utf8),
                                     [0x49, 0x49, 0x2A, 0], [0x4D, 0x4D, 0, 0x2A], Array("BM".utf8)]
        guard signatures.contains(where: { data.starts(with: $0) }) else { return nil }
        var picture = Pptx.Picture(name: name, data: data)
        if let crop = fill.child("srcRect") {
            func edge(_ key: String) -> Double { min(max(Self.fraction(crop[key]) ?? 0, 0), 0.99) }
            (picture.left, picture.top, picture.right, picture.bottom) = (edge("l"), edge("t"), edge("r"), edge("b"))
        }
        picture.alpha = Self.fraction(blip.child("alphaModFix")?["amt"]) ?? 1
        return picture
    }

    /// a dashed box naming what could not be drawn, counted for the banner.
    private mutating func placeholderBox(_ name: String, frame: CGRect) -> Pptx.Shape {
        result.missing[name, default: 0] += 1
        let grey = Pptx.Color(red: 0.45, green: 0.45, blue: 0.45)
        var label = Pptx.Run()
        label.text = "\(name) not shown"
        label.size = 12
        label.color = grey
        var paragraph = Pptx.Paragraph()
        paragraph.runs = [label]
        paragraph.alignment = .center
        var body = Pptx.TextBody()
        body.paragraphs = [paragraph]
        body.anchor = .middle
        var shape = Pptx.Shape()
        shape.frame = frame
        shape.line = Pptx.Line(color: grey, width: 1, dashed: true)
        shape.text = body
        return shape
    }

    // MARK: - tables and other frames

    private mutating func frame(_ node: XMLNode, _ part: Part, _ context: Context, space: Space,
                                into shapes: inout [Pptx.Shape]) throws {
        var outer = Pptx.Shape()
        guard let transform = node.child("xfrm"), place(&outer, transform, space) else { return }
        let data = node.find("graphicData")
        guard let table = data?.child("tbl") else {
            let kind = data?["uri"]?.split(separator: "/").last
            let name = kind == "chart" || kind == "chartex" ? "Chart"
                : kind == "diagram" ? "SmartArt" : "Embedded object"
            return try add(placeholderBox(name, frame: outer.frame), to: &shapes)
        }

        let theme = context.theme
        let properties = table.child("tblPr")
        // shortcut: the file rarely carries its table style, so all get powerpoint's default look
        let styled = properties?.child("tableStyleId") != nil
        let accent = theme.colors["accent1"] ?? .init(red: 0.27, green: 0.45, blue: 0.77)
        let white = Pptx.Color(red: 1, green: 1, blue: 1)
        func tint(_ amount: Double) -> Pptx.Color {
            .init(red: 1 - (1 - accent.red) * amount, green: 1 - (1 - accent.green) * amount,
                  blue: 1 - (1 - accent.blue) * amount)
        }
        let columns = (table.child("tblGrid")?.all("gridCol") ?? []).map { Self.points($0["w"]) ?? 0 }
        let rows = table.all("tr")
        let heights = rows.map { Self.points($0["h"]) ?? 0 }
        var y = outer.frame.minY
        for (index, row) in rows.enumerated() {
            var x = outer.frame.minX
            let header = index == 0 && properties?["firstRow"] == "1"
            for (column, cell) in row.all("tc").enumerated() where column < columns.count {
                defer { x += columns[column] * space.scaleX }
                if cell["hMerge"] == "1" || cell["vMerge"] == "1" { continue }
                let across = max(min(Int(cell["gridSpan"] ?? "") ?? 1, columns.count - column), 1)
                let down = max(min(Int(cell["rowSpan"] ?? "") ?? 1, rows.count - index), 1)
                var shape = Pptx.Shape()
                shape.frame = CGRect(x: x, y: y,
                                     width: columns[column..<column + across].reduce(0, +) * space.scaleX,
                                     height: heights[index..<index + down].reduce(0, +) * space.scaleY)
                let own = cell.child("tcPr")
                if own?.children.contains(where: { Self.fills.contains($0.name) }) == true {
                    shape.fill = try fill(in: own!, part: part, theme: theme)
                } else if styled {
                    let band = properties?["bandRow"] == "1" && (index - (properties?["firstRow"] == "1" ? 1 : 0)) % 2 == 0
                    shape.fill = .solid(header ? accent : tint(band ? 0.3 : 0.15))
                }
                let edges = ["lnL", "lnR", "lnT", "lnB"].compactMap { own?.child($0) }
                shape.line = line(Array(edges.prefix(1)), reference: nil, theme: theme)
                    ?? (edges.isEmpty ? Pptx.Line(color: styled ? white : .init(red: 0.6, green: 0.6, blue: 0.6),
                                                  width: 1) : nil)
                if let body = cell.child("txBody") {
                    var inset = XMLNode("bodyPr")
                    if let own {
                        let names = ["marL": "lIns", "marR": "rIns", "marT": "tIns", "marB": "bIns",
                                     "anchor": "anchor", "vert": "vert"]
                        inset = XMLNode("bodyPr", Dictionary(uniqueKeysWithValues:
                            own.attributes.compactMap { key, value in names[key].map { ($0, value) } }))
                    }
                    var lists = [defaultStyle].compactMap { $0 }
                    if header, styled {
                        let list = XMLNode("lstStyle")
                        let level = XMLNode("lvl1pPr")
                        level.children = [XMLNode("defRPr", ["b": "1"])]
                        list.children = [level]
                        lists.append(list)
                    }
                    shape.text = text(body, bodies: [inset], styles: lists, theme: theme,
                                      fontColor: header && styled ? white : nil, number: context.number)
                }
                try add(shape, to: &shapes)
            }
            y += heights[index] * space.scaleY
        }
    }

    // MARK: - looks

    private static let fills: Set<String> = ["noFill", "solidFill", "gradFill", "blipFill", "pattFill", "grpFill"]

    private mutating func fill(in node: XMLNode, part: Part, theme: PptxTheme,
                               placeholder: Pptx.Color? = nil) throws -> Pptx.Fill? {
        for child in node.children {
            switch child.name {
            case "solidFill": return theme.color(in: child, placeholder: placeholder).map { .solid($0) }
            case "gradFill":
                let stops = (child.child("gsLst")?.all("gs") ?? []).compactMap { stop in
                    theme.color(in: stop, placeholder: placeholder).map { (Self.fraction(stop["pos"]) ?? 0, $0) }
                }.sorted { $0.0 < $1.0 }
                guard stops.count > 1 else { return stops.first.map { .solid($0.1) } }
                return .gradient(stops, angle: Self.degrees(child.child("lin")?["ang"]) ?? 90)
            case "blipFill": return try image(child, part: part).map { .picture($0) }
            case "pattFill": return theme.color(in: child.child("bgClr")).map { .solid($0) }
            case "noFill": return nil
            default: continue
            }
        }
        return nil
    }

    /// nodes weakest first, over what the shape's style refers to.
    private func line(_ nodes: [XMLNode], reference: XMLNode?, theme: PptxTheme) -> Pptx.Line? {
        var color: Pptx.Color?
        var width = 0.75
        if let reference, reference["idx"] != "0" { color = theme.color(in: reference) }
        var line = Pptx.Line(color: .init(red: 0, green: 0, blue: 0), width: width)
        for node in nodes {
            if node.child("noFill") != nil { color = nil }
            if let solid = theme.color(in: node.child("solidFill")) { color = solid }
            if let first = theme.color(in: node.find("gs")) { color = first }
            width = Self.points(node["w"]) ?? width
            if let dash = node.child("prstDash")?["val"] { line.dashed = dash != "solid" }
            if let end = node.child("headEnd")?["type"] { line.startArrow = end != "none" }
            if let end = node.child("tailEnd")?["type"] { line.endArrow = end != "none" }
        }
        guard let color else { return nil }
        line.color = color
        line.width = max(width, 0.25)
        return line
    }

    private func geometry(_ properties: XMLNode) -> Pptx.Geometry? {
        if let preset = properties.child("prstGeom") {
            let guide = preset.child("avLst")?.child("gd")?["fmla"]?.split(separator: " ").last
            return .preset(preset["prst"] ?? "rect", adjust: Self.fraction(guide.map(String.init)))
        }
        guard let custom = properties.child("custGeom") else { return nil }
        var paths: [Pptx.Path] = []
        for node in custom.child("pathLst")?.all("path") ?? [] {
            var path = Pptx.Path(width: Self.number(node["w"]) ?? 0, height: Self.number(node["h"]) ?? 0)
            path.filled = node["fill"] != "none"
            path.stroked = node["stroke"] != "0" && node["stroke"] != "false"
            for command in node.children {
                let points = command.all("pt").compactMap { point -> CGPoint? in
                    guard let x = Self.number(point["x"]), let y = Self.number(point["y"]) else { return nil }
                    return CGPoint(x: x, y: y)
                }
                switch (command.name, points.count) {
                case ("moveTo", 1): path.commands.append(.move(points[0]))
                case ("lnTo", 1): path.commands.append(.line(points[0]))
                case ("cubicBezTo", 3): path.commands.append(.curve(points[0], points[1], points[2]))
                case ("quadBezTo", 2): path.commands.append(.quad(points[0], points[1]))
                case ("close", _): path.commands.append(.close)
                case ("arcTo", _):
                    guard let x = Self.number(command["wR"]), let y = Self.number(command["hR"]),
                          let start = Self.degrees(command["stAng"]), let sweep = Self.degrees(command["swAng"])
                    else { return .preset("rect", adjust: nil) }
                    path.commands.append(.arc(radiusX: x, radiusY: y, start: start * .pi / 180,
                                              sweep: sweep * .pi / 180))
                // shortcut: points given as formulas are not worked out; the shape becomes a box
                default: return .preset("rect", adjust: nil)
                }
            }
            paths.append(path)
        }
        return .paths(paths)
    }
}
