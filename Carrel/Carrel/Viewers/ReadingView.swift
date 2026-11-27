// SPDX-License-Identifier: GPL-3.0-only
//
//  ReadingView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelEngines
import CarrelServices
import UniformTypeIdentifiers
import WebKit

/// a note typeset in a web view that runs no page scripts and loads nothing from the network.
final class ReadingView: NSObject, WKNavigationDelegate {
    let view: WKWebView
    /// how far down the page is. kept here because asking the page is asynchronous.
    private(set) var scrollY = 0.0

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
    }

    func show(_ markdown: String, from folder: URL, scrollingTo y: Double? = nil) {
        if let y { scrollY = y }
        let body = MarkdownHTML.body(markdown) { Self.dataURL($0, from: folder) }
        view.loadHTMLString(Self.page(body), baseURL: nil)
    }

    func refreshScroll() {
        view.evaluateJavaScript("window.scrollY") { [weak self] value, _ in
            if let y = value as? Double { self?.scrollY = y }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("window.scrollTo(0, \(scrollY))")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType != .linkActivated {
            return decisionHandler(.allow)
        }
        // links leave for the browser; the page never navigates
        if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme) {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    /// images are inlined, so the page needs no file access at all.
    private static func dataURL(_ source: String, from folder: URL) -> String? {
        guard !source.contains(":"), !source.hasPrefix("/"), let path = source.removingPercentEncoding else {
            return nil
        }
        let url = folder.appending(path: path).standardizedFileURL
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              let mime = type.preferredMIMEType,
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= TextFile.limit,
              let data = try? Data(contentsOf: url) else { return nil }
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    private static func page(_ body: String) -> String {
        """
        <!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <style>
        :root { color-scheme: light dark; }
        body { font: 15px/1.6 -apple-system, sans-serif; max-width: 44em; margin: 0 auto; padding: 20px 24px 60px;
               overflow-wrap: break-word; }
        h1, h2, h3 { line-height: 1.25; }
        img { max-width: 100%; }
        pre, code { font: 13px ui-monospace, monospace; background: color-mix(in srgb, currentColor 8%, transparent);
                    border-radius: 4px; }
        code { padding: 1px 4px; }
        pre { padding: 10px 12px; overflow-x: auto; }
        pre code { padding: 0; background: none; }
        blockquote { margin: 0; padding-left: 14px; border-left: 3px solid color-mix(in srgb, currentColor 25%, transparent);
                     opacity: 0.8; }
        table { border-collapse: collapse; }
        th, td { border: 1px solid color-mix(in srgb, currentColor 25%, transparent); padding: 4px 10px; }
        li.task { list-style: none; }
        li.task > input { margin: 0 6px 0 -20px; }
        li.task > p { display: inline; }
        </style>
        \(body)
        """
    }
}
