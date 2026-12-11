//
//  Tab+BrowserActions.swift
//  dino
//

import SwiftUI
import WebKit
import Combine
import UniformTypeIdentifiers

extension Tab {
    var isInternalPage: Bool {
        url?.scheme == "dino"
    }

    /// Loads a user-typed string (resolved via URLParser).
    func load(text: String) {
        let destination = URLParser.parse(text)
        load(url: destination)
    }

    /// Loads a specific URL.
    func load(url: URL) {
        self.navigationSeq += 1
        let seq = self.navigationSeq
        self.lastNavigationStartTime = Date()
        self.lastNavigationError = nil

        let prev = self.url
        let involvesInternal = (prev?.scheme == "dino" || url.scheme == "dino")
        if prev != url && involvesInternal {
            if let p = prev {
                historyBackStack.append(p)
            } else if !isBlank {
                historyBackStack.append(nil)
            }
            historyForwardStack.removeAll()
        } else if prev != url && !historyForwardStack.isEmpty {
            historyForwardStack.removeAll()
        }

        self.url = url
        if url.scheme == "dino" {
            self.isBlank = false
            self.isLoading = false
            self.title = "Settings"
            updateNavigationState()
            return
        }

        if url.scheme == ExtensionManager.scheme || url.scheme == "webkit-extension" {
            if let host = url.host, let ext = ExtensionManager.shared.installed.first(where: { $0.id == host }) {
                self.title = ext.name
            }
            ensureConfiguration(for: url)
        }

        self.isBlank = (url.absoluteString == "about:blank")
        self.favicon = nil
        self.lastDialog = nil
        if let pending = self.pendingDialog {
            self.pendingDialog = nil
            self.dialogTimeoutTask?.cancel()
            self.dialogTimeoutTask = nil
            pending.resolve(nil)
        }
        webView.setMagnification(1.0, centeredAt: .zero)
        if webView.isLoading {
            webView.stopLoading()
        }
        if url.isFileURL {
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            if DinoAgentServer.isSensitivePath(resolved.path) {
                print("[dino] Blocked attempt to navigate to sensitive file: \(resolved.path)")
                DinoAgentServer.shared.recordSecurityAudit(type: "sensitive_file_blocked", message: "Navigation to sensitive file blocked: \(resolved.path)", isBlocked: true)
                self.isLoading = false
                self.title = "Access Denied"
                return
            }
            self.allowNextFileNavigation = true
            let ext = resolved.pathExtension.lowercased()
            let isWebDocument = ["html", "htm", "xhtml", "svg", "pdf"].contains(ext)
            let readTarget = isWebDocument && resolved.pathComponents.count > 3 ? resolved.deletingLastPathComponent() : resolved
            self.url = resolved
            if isWebDocument {
                self.currentNavigation = webView.loadFileURL(resolved, allowingReadAccessTo: readTarget)
            } else {
                if let data = try? Data(contentsOf: resolved) {
                    let mimeType = UTType(filenameExtension: ext)?.preferredMIMEType ?? "text/plain"
                    self.currentNavigation = webView.load(data, mimeType: mimeType, characterEncodingName: "utf-8", baseURL: resolved)
                } else {
                    self.currentNavigation = webView.loadFileURL(resolved, allowingReadAccessTo: readTarget)
                }
            }
        } else {
            let request = URLRequest(url: url)
            self.currentNavigation = webView.load(request)
        }
        recordNavigation(self.currentNavigation, for: seq)
        fetchFavicon(for: url)
        updateNavigationState()
    }

    /// Dynamically switches the web view configuration if navigating to an extension that requires WKWebExtensionContext.webViewConfiguration.
    func ensureConfiguration(for targetURL: URL) {
        guard (targetURL.scheme == ExtensionManager.scheme || targetURL.scheme == "webkit-extension"),
              let host = targetURL.host,
              activeExtensionHost != host,
              let targetConfig = ExtensionManager.shared.contexts[host]?.webViewConfiguration else {
            return
        }

        observers.forEach { $0.invalidate() }
        observers.removeAll()
        webView.stopLoading()
        detachContentHandlers(from: webView.configuration.userContentController)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.tab = nil

        let clonedConfig = (targetConfig.copy() as? WKWebViewConfiguration) ?? targetConfig
        let newUCC = clonedConfig.userContentController

        let newWebView = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 1180, height: 730), configuration: clonedConfig)
        newWebView.appearance = SettingsStore.shared.currentAppearance
        newWebView.customUserAgent = WebKitPool.customUserAgent
        newWebView.allowsBackForwardNavigationGestures = false
        newWebView.allowsMagnification = false
        newWebView.setMagnification(1.0, centeredAt: .zero)
        newWebView.pageZoom = 1.0
        if #available(macOS 13.3, *) {
            newWebView.isInspectable = true
        }
        newWebView.tab = self
        newWebView.navigationDelegate = self
        newWebView.uiDelegate = self
        attachContentHandlers(to: newUCC)
        self.activeExtensionHost = host
        objectWillChange.send()
        self.webView = newWebView
        setupObservers()

        if DinoHeadlessManager.isHeadless {
            DinoHeadlessManager.shared.attachTabWebView(webView)
        }
    }

    func goBack() {
        stepHistory(forward: false)
    }

    func goForward() {
        stepHistory(forward: true)
    }

    func stepHistory(forward: Bool) {
        let canNativeStep = forward ? webView.canGoForward : webView.canGoBack

        func popTarget() -> URL? {
            forward ? historyForwardStack.removeLast() : historyBackStack.removeLast()
        }
        func pushOpposite(_ current: URL) {
            if forward {
                historyBackStack.append(current)
            } else {
                historyForwardStack.append(current)
            }
        }
        func applyFallback(_ target: URL?) {
            if let cur = self.url {
                pushOpposite(cur)
            }
            if let target = target {
                if target.scheme == "dino" {
                    self.url = target
                    self.isBlank = false
                    self.title = "Settings"
                } else if isInternalPage {
                    self.url = target
                    self.isBlank = (target.absoluteString == "about:blank")
                    if webView.url == target {
                        self.title = webView.title ?? target.host ?? "New Tab"
                    } else {
                        self.currentNavigation = webView.load(URLRequest(url: target))
                    }
                } else {
                    load(url: target)
                }
            } else {
                self.url = nil
                self.isBlank = true
                self.title = "New Tab"
            }
            updateNavigationState()
        }

        let hasStack = forward ? !historyForwardStack.isEmpty : !historyBackStack.isEmpty
        if isInternalPage, hasStack {
            applyFallback(popTarget())
            return
        }

        if canNativeStep {
            _ = forward ? webView.goForward() : webView.goBack()
            updateNavigationState()
            return
        }

        if hasStack {
            applyFallback(popTarget())
        }
    }

    func reload() {
        if isInternalPage { return }
        self.currentNavigation = webView.reload()
    }

    func stopLoading() {
        webView.stopLoading()
    }

    // MARK: - Browser Page Zoom (Standards-compliant HTML reflow zoom: ⌘+, ⌘-, ⌘0)
    var currentZoom: Double {
        webView.pageZoom
    }

    func zoomIn() {
        guard !isInternalPage else { return }
        let next = min(webView.pageZoom + 0.1, 3.0)
        webView.pageZoom = (next * 10).rounded() / 10.0
    }

    func zoomOut() {
        guard !isInternalPage else { return }
        let next = max(webView.pageZoom - 0.1, 0.5)
        webView.pageZoom = (next * 10).rounded() / 10.0
    }

    func resetZoom() {
        guard !isInternalPage else { return }
        webView.pageZoom = 1.0
        if webView.magnification != 1.0 {
            webView.setMagnification(1.0, centeredAt: .zero)
        }
    }

    func findInPage(_ query: String, forward: Bool = true) {
        let line = query.split(whereSeparator: \.isNewline).joined(separator: " ")
        let cleanQuery = String(line.prefix(200))
        self.findQuery = cleanQuery
        guard !cleanQuery.isEmpty else {
            clearFind()
            return
        }

        let config = WKFindConfiguration()
        config.backwards = !forward
        config.caseSensitive = false
        config.wraps = true

        webView.find(cleanQuery, configuration: config) { [weak self] result in
            Task { @MainActor in
                self?.findHasMatches = result.matchFound
            }
        }

        // Count occurrences
        let js = """
        (function(q, limit) {
            const t = document.body ? document.body.innerText.toLocaleLowerCase() : "";
            const n = String(q).toLocaleLowerCase();
            if (!n) return 0;
            let c = 0, at = t.indexOf(n);
            while (at !== -1 && c < limit) { c++; at = t.indexOf(n, at + n.length); }
            return c;
        })(\(cleanQuery.debugDescription), 1000);
        """
        webView.evaluateJavaScript(js) { [weak self] val, _ in
            Task { @MainActor in
                if let num = val as? NSNumber {
                    self?.findCount = min(max(num.intValue, 1), 1000)
                } else {
                    self?.findCount = nil
                }
            }
        }
    }

    func clearFind() {
        findQuery = ""
        findHasMatches = false
        findCount = nil
        webView.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
    }

    func closeFind() {
        isFindBarVisible = false
        clearFind()
    }

}
