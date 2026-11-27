// SPDX-License-Identifier: GPL-3.0-only
//
//  icon.swift
//  scripts
//
//  Created by Saad on 27/11/26.
//

// draws the app icon: books on a shelf. run from the repo root with `swift scripts/icon.swift`.
// drawn by hand because sf symbols may not be used in app icons.
import AppKit

let folder = URL(fileURLWithPath: "Carrel/Carrel/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat, _ fill: NSColor) {
    fill.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height),
                 xRadius: radius, yRadius: radius).fill()
}

/// on a 1024 point canvas, with the margin macos icons leave around the plate.
func draw() {
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: color(0x2f9c95), ending: color(0x3f3d9e))?.draw(in: plate, angle: 90)

    // spines: x, width, height, color
    for (x, width, height, hex) in [(242, 112, 430, 0xf4efe2), (368, 90, 366, 0xf2b84b), (472, 118, 470, 0xf4efe2)] {
        box(CGFloat(x), 300, CGFloat(width), CGFloat(height), 18, color(hex))
        box(CGFloat(x), 300 + CGFloat(height) - 92, CGFloat(width), 26, 0, color(0x2b2a6b).withAlphaComponent(0.35))
    }
    // the last book leans on the others
    NSGraphicsContext.saveGraphicsState()
    let lean = NSAffineTransform()
    lean.translateX(by: 750, yBy: 300)
    lean.rotate(byDegrees: 16)
    lean.concat()
    box(-52, 0, 100, 400, 18, color(0xe8735a))
    NSGraphicsContext.restoreGraphicsState()

    box(222, 262, 580, 38, 19, color(0xf4efe2))
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        let fit = NSAffineTransform()
        fit.scale(by: CGFloat(pixels) / 1024)
        fit.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let png = image.representation(using: .png, properties: [:])!
        try png.write(to: folder.appending(path: "icon_\(points)@\(scale)x.png"))
    }
}
