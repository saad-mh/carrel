// SPDX-License-Identifier: GPL-3.0-only
//
//  Lines.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import CoreGraphics
import Foundation

/// the geometry of marking and unmarking lines of text.
public enum Lines {
    /// what is left of `rects` once `cuts` are taken out, line by line. untouched rects come back as they were.
    // shortcut: assumes text runs along x in page space; sideways text unmarks coarsely.
    public static func subtract(_ cuts: [CGRect], from rects: [CGRect]) -> [CGRect] {
        cuts.reduce(rects) { left, cut in
            left.flatMap { rect -> [CGRect] in
                let half: CGFloat = min(rect.height, cut.height) / 2
                let sameLine = abs(rect.midY - cut.midY) < half
                guard sameLine, cut.minX < rect.maxX, cut.maxX > rect.minX else { return [rect] }
                let ends: [(from: CGFloat, to: CGFloat)] = [(rect.minX, cut.minX), (cut.maxX, rect.maxX)]
                // slivers under a point are rounding, not text
                return ends.filter { $0.to - $0.from > 1 }
                    .map { CGRect(x: $0.from, y: rect.minY, width: $0.to - $0.from, height: rect.height) }
            }
        }
    }
}
