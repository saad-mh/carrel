// SPDX-License-Identifier: GPL-3.0-only
//
//  WebViewer.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import CarrelServices
import Observation
import SwiftUI
import WebKit

enum ContentBlocker {
    static let key = "blockContent"

    private static let compiled = Task<WKContentRuleList?, Never> {
        do {
            return try await WKContentRuleListStore.default()
                .compileContentRuleList(forIdentifier: "carrel", encodedContentRuleList: ContentRules.json)
        } catch {
            NSLog("carrel: content rules not compiled: \(error.localizedDescription)")
            return nil
        }
    }

    static func install(into controller: WKUserContentController) async {
        guard UserDefaults.standard.object(forKey: key) as? Bool ?? true,
              let list = await compiled.value else { return }
        controller.add(list)
    }
}

/// a web page in a tab.
@Observable
final class WebViewer: NSObject, DocumentViewer, WKNavigationDelegate, WKUIDelegate {
    @ObservationIgnored let view: WKWebView
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private let tab: UUID
    @ObservationIgnored private let saved: ViewState
    /// done once the blocking rules are in, so nothing loads without them.
    @ObservationIgnored private var ready: Task<Void, Never>?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    var address = ""
    private(set) var page: URL?
    /// the address last put into the history.
    @ObservationIgnored private var visited: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var problem: String?
    private(set) var addressRequests = 0
    var isFinding = false
    var query = ""
    private(set) var notFound = false

    init(tab: CarrelServices.Tab, model: AppModel) {
        let configuration = WKWebViewConfiguration()
        // pages may only open windows when clicked
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        view = WKWebView(frame: .zero, configuration: configuration)
        self.model = model
        self.tab = tab.id
        saved = tab.view
        super.init()

        page = tab.web?.scheme == "about" ? nil : tab.web
        address = page?.absoluteString ?? ""
        // a restored page is not a new visit
        visited = model.unvisited.contains(tab.id) ? nil : page
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.pageZoom = tab.view.zoom ?? 1

        observations = [
            watch(\.url) {
                $0.moved()
                // pages that change address without loading
                if !$0.view.isLoading { $0.visit() }
            },
            watch(\.title) { $0.moved() },
            watch(\.canGoBack) { $0.canGoBack = $0.view.canGoBack },
            watch(\.canGoForward) { $0.canGoForward = $0.view.canGoForward },
            watch(\.isLoading) { $0.isLoading = $0.view.isLoading },
        ]

        let controller = configuration.userContentController
        ready = Task { await ContentBlocker.install(into: controller) }
        let history = model.history[tab.id]
        let start = page
        whenReady { view in
            if let history {
                view.interactionState = history
            } else if let start {
                view.load(URLRequest(url: start))
            }
        }
    }

    private func watch<Value>(_ path: KeyPath<WKWebView, Value>,
                              _ change: @escaping @MainActor (WebViewer) -> Void) -> NSKeyValueObservation {
        view.observe(path) { [weak self] _, _ in
            MainActor.assumeIsolated {
                if let self { change(self) }
            }
        }
    }

    private func whenReady(_ work: @escaping (WKWebView) -> Void) {
        Task { [ready, view] in
            await ready?.value
            work(view)
        }
    }

    private func moved() {
        if let url = view.url, url.absoluteString != "about:blank", url != page {
            page = url
            address = url.absoluteString
        }
        model?.webMoved(tab, to: view.url, view: capture())
        if let url = view.url, url == visited, let title = view.title, !title.isEmpty {
            model?.retitle(page: url, title: title)
        }
    }

    private func visit() {
        guard let url = view.url, url != visited else { return }
        visited = url
        // only now: a tab hidden before its page arrived is still unvisited
        model?.unvisited.remove(tab)
        model?.record(page: url, title: view.title)
    }

    /// back and forward, kept while the tab is out of view.
    var history: Any? { view.url == nil ? nil : view.interactionState }

    var body: AnyView { AnyView(WebPage(viewer: self)) }

    func capture() -> ViewState {
        let title = view.title.flatMap { $0.isEmpty ? nil : $0 }
        let zoom = view.pageZoom
        // until the page arrives, the saved title is still the right one
        return ViewState(zoom: zoom == 1 ? nil : zoom, title: title ?? (view.url == nil ? saved.title : nil))
    }

    func zoom(_ zoom: Zoom) {
        switch zoom {
        case .in: view.pageZoom = min(view.pageZoom * 1.15, 4)
        case .out: view.pageZoom = max(view.pageZoom / 1.15, 0.5)
        case .actual, .fit: view.pageZoom = 1
        }
    }

    func find() { isFinding = true }

    func search(backwards: Bool = false) {
        guard !query.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        view.find(query, configuration: configuration) { [weak self] result in
            self?.notFound = !result.matchFound
        }
    }

    // MARK: - actions

    func go() {
        guard let url = WebAddress.url(from: address) else { return }
        problem = nil
        page = url
        address = url.absoluteString
        whenReady { $0.load(URLRequest(url: url)) }
        view.window?.makeFirstResponder(view)
    }

    func editAddress() { addressRequests += 1 }

    func reload() {
        problem = nil
        // a page that never arrived has nothing to reload
        if let page, view.url != page {
            whenReady { $0.load(URLRequest(url: page)) }
        } else {
            view.reload()
        }
    }

    func toggleBookmark() {
        guard let page else { return NSSound.beep() }
        model?.toggleBookmark(page, title: view.title ?? "")
    }

    var isBookmarked: Bool { page.map { model?.isBookmarked($0) == true } ?? false }
    var downloading: Int { model?.downloads.count ?? 0 }

    /// saves what the tab shows, such as a pdf webkit displays itself.
    func download() {
        guard let url = view.url else { return NSSound.beep() }
        view.startDownload(using: URLRequest(url: url)) { [weak model] in model?.downloads.take($0) }
    }

    // MARK: - navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if ["http", "https", "about", "data", "blob"].contains(url.scheme?.lowercased()) {
            return decisionHandler(.allow)
        }
        // pages may start mail, and only when clicked
        if url.scheme?.lowercased() == "mailto", action.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        let attached = disposition?.lowercased().hasPrefix("attachment") == true
        decisionHandler(attached || !response.canShowMIMEType ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        model?.downloads.take(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        model?.downloads.take(download)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        visit()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        problem = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        let error = error as NSError
        // stopping, or turning a load into a download, is not a failure
        if error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102) { return }
        problem = error.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        problem = "This page stopped working."
    }

    // MARK: - what pages ask for

    /// links that want a new window get a tab in this pane.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme), let model {
            model.openWeb(url, in: model.layout.pane(containing: tab)?.id)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        _ = ask(message, from: frame, cancel: false)
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        completionHandler(ask(message, from: frame, cancel: true))
    }

    private func ask(_ message: String, from frame: WKFrameInfo, cancel: Bool) -> Bool {
        let alert = NSAlert()
        // named after the site, so a page can't pass itself off as carrel
        alert.messageText = "\(frame.securityOrigin.host) says"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        return alert.runModal() == .alertFirstButtonReturn
    }
}

private struct WebPage: View {
    @Bindable var viewer: WebViewer
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                button("chevron.left", "Back") { viewer.view.goBack() }
                    .disabled(!viewer.canGoBack)
                button("chevron.right", "Forward") { viewer.view.goForward() }
                    .disabled(!viewer.canGoForward)
                if viewer.isLoading {
                    button("xmark", "Stop") { viewer.view.stopLoading() }
                } else {
                    button("arrow.clockwise", "Reload") { viewer.reload() }
                        .disabled(viewer.page == nil)
                }
                TextField("Search or enter address", text: $viewer.address)
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                    .onSubmit { viewer.go() }
                if viewer.downloading > 0 {
                    ProgressView()
                        .controlSize(.small)
                        .help("Downloading")
                        .accessibilityLabel("Downloading")
                }
                Group {
                    button(viewer.isBookmarked ? "star.fill" : "star",
                           viewer.isBookmarked ? "Remove Bookmark" : "Bookmark") { viewer.toggleBookmark() }
                    button("arrow.down.circle", "Download") { viewer.download() }
                    button("safari", "Open in Default Browser") {
                        if let page = viewer.page { NSWorkspace.shared.open(page) }
                    }
                }
                .disabled(viewer.page == nil)
            }
            .controlSize(.small)
            .padding(4)
            Divider()
            if viewer.isFinding {
                FindBar(query: $viewer.query, notFound: viewer.notFound,
                        search: { viewer.search(backwards: $0) }, close: { viewer.isFinding = false })
            }
            if let problem = viewer.problem {
                VStack(spacing: 12) {
                    Text(problem)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Try Again") { viewer.reload() }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Hosted(view: viewer.view)
            }
        }
        .onAppear { if viewer.page == nil { typing = true } }
        .onChange(of: viewer.addressRequests) { typing = true }
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .help(title)
            .accessibilityLabel(title)
    }
}
