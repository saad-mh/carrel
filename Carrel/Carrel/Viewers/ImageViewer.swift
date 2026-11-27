// SPDX-License-Identifier: GPL-3.0-only
//
//  ImageViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import ImageIO
import SwiftUI

final class ImageViewer: DocumentViewer {
    // shortcut: decode capped at 4096 px and animations show one frame; tile if deep zoom matters.
    private static let maxPixels = 4096

    private let scroll = FittingScrollView()
    private var pending: ViewState?
    private let settle = Settle()
    /// follow the pane size until the user picks a zoom.
    private var fits: Bool

    init?(url: URL, state: ViewState) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Double,
              let height = info[kCGImagePropertyPixelHeight] as? Double,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: Self.maxPixels,
              ] as CFDictionary)
        else { return nil }

        // orientations 5 to 8 are rotated a quarter turn
        let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let size = NSSize(width: rotated ? height : width, height: rotated ? width : height)
        let imageView = NSImageView(frame: NSRect(origin: .zero, size: size))
        imageView.image = NSImage(cgImage: image, size: size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.setAccessibilityLabel(url.lastPathComponent)

        pending = state
        fits = state.zoom == nil
        scroll.contentView = CentringClipView()
        scroll.documentView = imageView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.02
        scroll.maxMagnification = 16
        scroll.onResize = { [weak self] in self?.arrange() }
        scroll.onPinch = { [weak self] in self?.fits = false }
    }

    var body: AnyView { AnyView(Hosted(view: scroll)) }

    private func arrange() {
        guard scroll.frame.width > 0, let image = scroll.documentView else { return }
        if pending != nil { settle { [weak self] in self?.restore() } }
        if fits {
            let size = scroll.frame.size
            // shrink to fit, never enlarge
            scroll.magnification = min(1, size.width / image.frame.width, size.height / image.frame.height)
        }
    }

    private func restore() {
        guard let state = pending, let image = scroll.documentView else { return }
        pending = nil
        if let zoom = state.zoom {
            scroll.magnification = zoom
            image.scroll(NSPoint(x: state.x ?? 0, y: state.y ?? 0))
        }
    }

    func capture() -> ViewState {
        if let pending { return pending }
        if fits { return ViewState() }
        let origin = scroll.contentView.bounds.origin
        return ViewState(x: origin.x, y: origin.y, zoom: scroll.magnification)
    }

    func zoom(_ zoom: Zoom) {
        fits = zoom == .fit
        switch zoom {
        case .in: scroll.magnification *= 1.25
        case .out: scroll.magnification /= 1.25
        case .actual: scroll.magnification = 1
        case .fit: arrange()
        }
    }

    func find() {}
}

private final class FittingScrollView: NSScrollView {
    var onResize: () -> Void = {}
    var onPinch: () -> Void = {}

    override func layout() {
        super.layout()
        onResize()
    }

    override func magnify(with event: NSEvent) {
        onPinch()
        super.magnify(with: event)
    }
}

private final class CentringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let document = documentView?.frame else { return rect }
        if rect.width > document.width { rect.origin.x = (document.width - rect.width) / 2 }
        if rect.height > document.height { rect.origin.y = (document.height - rect.height) / 2 }
        return rect
    }
}
