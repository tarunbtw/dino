//
//  ExtensionPopupWindow.swift
//  dino
//
//  Created for Dino Browser.
//  Dedicated floating NSWindow adapter conforming to WKWebExtensionWindow
//  so MV3 extensions (including wallets using chrome.windows.create({ type: "popup" }))
//  open isolated approval windows without hijacking browser tabs.
//

import AppKit
import SwiftUI
import WebKit

@MainActor
final class ExtensionPopupWindow: NSObject, WKWebExtensionWindow, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate {
    let id = UUID()
    let extensionID: String
    weak var extensionContext: WKWebExtensionContext?
    weak var manager: ExtensionManager?
    private weak var returnWindow: NSWindow?

    let window: NSWindow
    let webView: WKWebView
    private lazy var tabAdapter = ExtensionPopupWindowTab(popupWindow: self)
    private var isClosed: Bool = false

    init?(
        requestedFrame: CGRect?,
        webConfiguration: WKWebViewConfiguration,
        extensionContext: WKWebExtensionContext,
        manager: ExtensionManager,
        returnWindow: NSWindow?
    ) {
        self.extensionID = extensionContext.uniqueIdentifier
        self.extensionContext = extensionContext
        self.manager = manager
        self.returnWindow = returnWindow

        let defaultSize = NSSize(width: 380, height: 620)
        let parentFrame = returnWindow?.frame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 200, y: 200, width: 1000, height: 700)

        let raw = requestedFrame ?? .null
        let width = (raw.width.isFinite && raw.width >= 180) ? min(raw.width, 1200) : defaultSize.width
        let height = (raw.height.isFinite && raw.height >= 180) ? min(raw.height, 1000) : defaultSize.height
        let x = raw.origin.x.isFinite ? raw.origin.x : (parentFrame.midX - width / 2)
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? parentFrame.maxY
        let y = raw.origin.y.isFinite ? (primaryTop - raw.origin.y - height) : (parentFrame.midY - height / 2)
        let targetFrame = NSRect(x: x, y: y, width: width, height: height)

        let panel = NSWindow(
            contentRect: targetFrame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = NSColor(Theme.frame)
        panel.title = extensionContext.webExtension.displayName ?? "Extension"

        let web = WKWebView(frame: NSRect(origin: .zero, size: targetFrame.size), configuration: webConfiguration)
        web.isInspectable = true
        web.autoresizingMask = [.width, .height]
        web.underPageBackgroundColor = NSColor(Theme.page)

        self.window = panel
        self.webView = web
        super.init()

        panel.delegate = self
        web.uiDelegate = self
        web.navigationDelegate = self
        panel.contentView = web
    }

    convenience init?(
        configuration: WKWebExtension.WindowConfiguration,
        extensionContext: WKWebExtensionContext,
        manager: ExtensionManager,
        returnWindow: NSWindow?
    ) {
        guard let webConfig = extensionContext.webViewConfiguration else { return nil }
        self.init(
            requestedFrame: configuration.frame,
            webConfiguration: webConfig,
            extensionContext: extensionContext,
            manager: manager,
            returnWindow: returnWindow
        )
    }

    func present(urls: [URL], focused: Bool) {
        manager?.registerPopupWindow(self)
        manager?.controller.didOpenWindow(self)
        manager?.controller.didOpenTab(tabAdapter)

        if let first = urls.first {
            webView.load(URLRequest(url: first))
        }
        if focused {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            manager?.controller.didFocusWindow(self)
        } else {
            window.orderFront(nil)
        }
    }

    func clientRecord() -> [String: Any]? {
        guard !isClosed, let url = webView.url else { return nil }
        return [
            "id": "popup-\(id.uuidString)",
            "url": url.absoluteString,
            "visible": window.isVisible,
            "focused": window.isKeyWindow
        ]
    }

    // MARK: - NSWindowDelegate & WKUIDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        manager?.controller.didFocusWindow(self)
    }

    func windowWillClose(_ notification: Notification) {
        tearDown(closeWindow: false)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let pageTitle = webView.title, !pageTitle.isEmpty {
            window.title = pageTitle
        }
        manager?.controller.didChangeTabProperties([.title, .URL, .loading], for: tabAdapter)
    }

    func webViewDidClose(_ webView: WKWebView) {
        tearDown(closeWindow: true)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            let isOwn = (url.scheme == ExtensionManager.scheme || url.scheme == "webkit-extension") && url.host == extensionID
            manager?.store?.newTab(url: url, configuration: isOwn ? configuration : nil, select: true)
        }
        return nil
    }

    fileprivate func tearDown(closeWindow: Bool) {
        guard !isClosed else { return }
        isClosed = true
        if closeWindow {
            window.close()
        }
        manager?.controller.didCloseTab(tabAdapter, windowIsClosing: true)
        manager?.controller.didCloseWindow(self)
        manager?.unregisterPopupWindow(self)
        if let returnWindow, returnWindow.isVisible {
            returnWindow.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - WKWebExtensionWindow

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        isClosed ? [] : [tabAdapter]
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        isClosed ? nil : tabAdapter
    }

    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType {
        .popup
    }

    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        if window.isMiniaturized { return .minimized }
        return .normal
    }

    func isPrivate(for context: WKWebExtensionContext) -> Bool {
        false
    }

    func isFocused(for context: WKWebExtensionContext) -> Bool {
        window.isKeyWindow
    }

    func frame(for context: WKWebExtensionContext) -> CGRect {
        window.frame
    }

    func focus(for context: WKWebExtensionContext) async throws {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        manager?.controller.didFocusWindow(self)
    }

    func close(for context: WKWebExtensionContext) async throws {
        tearDown(closeWindow: true)
    }
}

@MainActor
private final class ExtensionPopupWindowTab: NSObject, WKWebExtensionTab {
    unowned let popupWindow: ExtensionPopupWindow

    init(popupWindow: ExtensionPopupWindow) {
        self.popupWindow = popupWindow
        super.init()
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        popupWindow
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        0
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        popupWindow.webView
    }

    func title(for context: WKWebExtensionContext) -> String? {
        popupWindow.webView.title
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        popupWindow.webView.url
    }

    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool {
        !popupWindow.webView.isLoading
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        true
    }

    func activate(for context: WKWebExtensionContext) async throws {
        try await popupWindow.focus(for: context)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws {
        popupWindow.webView.load(URLRequest(url: url))
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        if fromOrigin {
            popupWindow.webView.reloadFromOrigin()
        } else {
            popupWindow.webView.reload()
        }
    }

    func close(for context: WKWebExtensionContext) async throws {
        popupWindow.tearDown(closeWindow: true)
    }
}
