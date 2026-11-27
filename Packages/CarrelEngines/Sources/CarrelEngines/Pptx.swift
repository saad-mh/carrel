// SPDX-License-Identifier: GPL-3.0-only
//
//  Pptx.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import CoreGraphics
import Foundation

/// a presentation as plain values. inheritance, themes, groups and tables are already
/// resolved, so drawing a slide is just drawing its shapes in order. lengths are points.
public struct Pptx: Sendable {
    public struct Slide: Sendable {
        public var background: Fill?
        public var shapes: [Shape] = []
        public var notes = ""

        /// what the slide says, for find and copy.
        public var text: String {
            shapes.compactMap(\.text).flatMap(\.paragraphs)
                .map { $0.runs.map(\.text).joined() }
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    public struct Shape: Sendable {
        public var frame = CGRect.zero
        /// degrees, clockwise.
        public var rotation = 0.0
        public var flipH = false, flipV = false
        public var geometry = Geometry.preset("rect", adjust: nil)
        public var fill: Fill?
        public var line: Line?
        public var picture: Picture?
        public var text: TextBody?
    }

    public enum Geometry: Sendable {
        /// a built-in outline by name, with its first adjustment as a fraction.
        case preset(String, adjust: Double?)
        case paths([Path])
    }

    public struct Path: Sendable {
        /// the space the commands are in, stretched over the shape.
        public var width: Double, height: Double
        public var filled = true, stroked = true
        public var commands: [Command] = []
    }

    public enum Command: Sendable {
        case move(CGPoint), line(CGPoint), close
        case curve(CGPoint, CGPoint, CGPoint), quad(CGPoint, CGPoint)
        /// radians, clockwise on screen.
        case arc(radiusX: Double, radiusY: Double, start: Double, sweep: Double)
    }

    public struct Color: Sendable, Equatable {
        public var red: Double, green: Double, blue: Double
        public var alpha = 1.0
    }

    public enum Fill: Sendable {
        case solid(Color)
        /// angle in degrees, clockwise from left to right.
        case gradient([(Double, Color)], angle: Double)
        case picture(Picture)
    }

    public struct Line: Sendable {
        public var color: Color
        public var width: Double
        public var dashed = false
        public var startArrow = false, endArrow = false
    }

    public struct Picture: Sendable {
        /// the part's name, so each image is decoded once.
        public var name: String
        public var data: Data
        /// fractions cut from each edge.
        public var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0
        public var alpha = 1.0
    }

    public struct TextBody: Sendable {
        public var paragraphs: [Paragraph] = []
        public var left = 7.2, top = 3.6, right = 7.2, bottom = 3.6
        public var anchor = Anchor.top
        public var wraps = true
        /// powerpoint shrinks this text to fit its box.
        public var shrinks = false
        public var scale = 1.0
        /// degrees the text is turned within its box.
        public var rotation = 0.0
    }

    public enum Anchor: Sendable { case top, middle, bottom }
    public enum Alignment: Sendable { case left, center, right, justified }

    public struct Paragraph: Sendable {
        public var runs: [Run] = []
        public var alignment = Alignment.left
        public var marginLeft = 0.0, indent = 0.0
        public var bullet: Run?
        /// a multiple of the line height, unless exact points are given.
        public var lineMultiple = 1.0
        public var linePoints: Double?
        public var spaceBefore = 0.0, spaceAfter = 0.0
        public var rightToLeft = false
        /// the size of an empty line.
        public var size = 18.0
    }

    public struct Run: Sendable {
        public var text = ""
        public var font: String?
        public var size = 18.0
        public var bold = false, italic = false, underline = false, strikethrough = false
        /// a fraction of the size, positive for superscript.
        public var baseline = 0.0
        public var color = Color(red: 0, green: 0, blue: 0)

        public init() {}
    }

    public var width = 720.0, height = 540.0
    public var slides: [Slide] = []
    /// how many of each unsupported thing were left out.
    public var missing: [String: Int] = [:]

    public static func read(_ url: URL) throws -> Pptx {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= OfficePackage.Limits().file else { throw OfficeError.tooLarge }
        return try parse(Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func parse(_ data: Data) throws -> Pptx {
        var parser = PptxParser(try OfficePackage(data: data))
        return try parser.presentation()
    }
}
