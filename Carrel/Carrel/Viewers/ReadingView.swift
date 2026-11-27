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

/// a document typeset in a web view that runs no page scripts and loads nothing from the network.
final class ReadingView: NSObject, WKNavigationDelegate {
    let view: WKWebView
    /// how far down the page is. kept here because asking the page is asynchronous.
    private(set) var scrollY = 0.0
    var onLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
    }

    func show(_ markdown: String, from folder: URL, scrollingTo y: Double? = nil) {
        show(body: MarkdownHTML.body(markdown) { Self.dataURL($0, from: folder) }, scrollingTo: y)
    }

    func show(body: String, scrollingTo y: Double? = nil) {
        if let y { scrollY = y }
        view.loadHTMLString(Self.page(body), baseURL: nil)
    }

    func refreshScroll() {
        view.evaluateJavaScript("window.scrollY") { [weak self] value, _ in
            if let y = value as? Double { self?.scrollY = y }
        }
    }

    /// the selection, or else the whole page. words are marked by selecting them.
    func reading(_ done: @escaping (Reading?) -> Void) {
        view.evaluateJavaScript(Self.collect) { [weak self] value, _ in
            guard let found = value as? [String: Any], let text = found["text"] as? String,
                  var from = found["from"] as? Int, var to = found["to"] as? Int else { return done(nil) }
            if from >= to { (from, to) = (0, (text as NSString).length) }
            let part = (text as NSString).substring(with: NSRange(location: from, length: to - from))
            done(Reading(text: part) { range in
                let call = range.map { "carrelMark(\(from + $0.location), \(from + NSMaxRange($0)))" }
                self?.view.evaluateJavaScript(call ?? "getSelection().removeAllRanges()")
            })
        }
    }

    /// gathers the page's text, remembering which node holds each stretch of it.
    private static let collect = """
        (() => {
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            const parts = [], selection = getSelection();
            const range = selection.rangeCount && !selection.isCollapsed ? selection.getRangeAt(0) : null;
            let text = "", block = null, from = -1, to = -1;
            for (let node; (node = walker.nextNode());) {
                if (node.parentElement.closest("style, script, .missing")) continue;
                const parent = node.parentElement.closest("p, li, h1, h2, h3, h4, h5, h6, td, th, pre, blockquote, div");
                // paragraphs must not run together
                if (text && parent !== block) text += "\\n";
                block = parent;
                const at = text.length;
                if (range && range.intersectsNode(node)) {
                    if (from < 0) from = at + (node === range.startContainer ? range.startOffset : 0);
                    to = at + (node === range.endContainer ? range.endOffset : node.length);
                }
                parts.push([node, at]);
                text += node.data;
            }
            window.carrelMark = (start, end) => {
                const place = (offset, isEnd) => {
                    const part = parts.findLast(p => isEnd ? p[1] < offset : p[1] <= offset);
                    return part && [part[0], Math.min(offset - part[1], part[0].length)];
                };
                const a = place(start, false), b = place(end, true);
                if (!a || !b || !a[0].isConnected) return;
                getSelection().setBaseAndExtent(a[0], a[1], b[0], b[1]);
                const box = getSelection().getRangeAt(0).getBoundingClientRect();
                if (box.top < 0 || box.bottom > innerHeight) scrollBy(0, box.top - innerHeight / 3);
            };
            return { text, from, to };
        })()
        """

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("window.scrollTo(0, \(scrollY))")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // jumps within the page, such as to a footnote, stay in it
        if action.navigationType != .linkActivated || action.request.url?.scheme == "about" {
            return decisionHandler(.allow)
        }
        // links leave for a web tab or another app; this page never navigates
        if let url = action.request.url { follow(url, web: onLink) }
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
        .docx p, .docx li { white-space: pre-wrap; tab-size: 4; }
        .docx p { margin: 0 0 0.6em; }
        .docx td > p, .docx th > p, .docx .notes p { margin: 0; }
        .docx td, .docx th { vertical-align: top; text-align: start; }
        .docx img { height: auto; }
        .docx .title { font-size: 2.2em; }
        .docx .notes { font-size: 0.85em; }
        .fill { color: black; }
        a .ink { color: inherit; }
        .ink { color: var(--ink); }
        .ink.fill { color: var(--ink); }
        @media (prefers-color-scheme: dark) {
            /* dark ink would vanish into a dark page */
            .ink:not(.fill) { color: color-mix(in srgb, var(--ink) 55%, white); }
        }
        .missing { font: 12px -apple-system, sans-serif; padding: 2px 6px; border-radius: 4px; opacity: 0.7;
                   border: 1px dashed currentColor; }
        </style>
        \(body)
        """
    }
}
