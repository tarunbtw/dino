//
//  ExtensionPopup.swift
//  dino
//
//  Created by tarun on 10/12/26.
//

import AppKit
import QuartzCore
import SwiftUI
import WebKit

private final class FloatingExtensionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Manages an extension's action popup in a floating, origin-anchored Dino surface panel,
/// sized directly to intrinsic DOM content with zero empty margin or unstyled load flash.
@MainActor
final class ExtensionPopup: NSObject, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate {
    static let shared = ExtensionPopup()

    private var panel: FloatingExtensionPanel?
    private var stageView: NSView?
    private var web: WKWebView?
    private var page: PopupPage?
    private(set) var extensionID: String?
    private weak var button: NSView?
    private weak var parentWindow: NSWindow?
    private var closedByButton: (id: String, at: Date)?
    private var eventMonitor: Any?
    private var isRevealed = false
    private var currentSize = NSSize(width: 280, height: 320)

    var view: WKWebView? { web }
    var isUp: Bool { panel?.isVisible == true }

    func client(of id: String) -> [String: Any]? {
        guard panel?.isVisible == true, extensionID == id, let web, let url = web.url else { return nil }
        return ["id": "popup", "url": url.absoluteString, "visible": true, "focused": panel?.isKeyWindow == true]
    }

    private static var lastSize: [String: NSSize] = [:]

    func show(_ url: URL, for context: WKWebExtensionContext, from anchor: NSView?) {
        close()
        guard let configuration = context.webViewConfiguration else { return }

        let hostWindow = anchor?.window ?? NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
        guard hostWindow != nil || NSScreen.main != nil else { return }

        let initialSize = ExtensionPopup.lastSize[context.uniqueIdentifier] ?? NSSize(width: 280, height: 320)
        currentSize = initialSize
        isRevealed = false

        let stage = NSView(frame: NSRect(origin: .zero, size: initialSize))
        stage.wantsLayer = true
        stage.layer?.cornerRadius = Theme.floatingRadius
        stage.layer?.cornerCurve = .continuous
        stage.layer?.masksToBounds = true
        stage.layer?.backgroundColor = NSColor(Theme.floatingSurface).cgColor
        stage.layer?.borderWidth = 0.75
        stage.layer?.borderColor = NSColor(Theme.floatingBorder).cgColor

        let web = WKWebView(frame: NSRect(origin: .zero, size: initialSize), configuration: configuration)
        web.isInspectable = true
        web.uiDelegate = self
        web.navigationDelegate = self
        web.autoresizingMask = [.width, .height]
        web.underPageBackgroundColor = NSColor(Theme.floatingSurface)
        web.alphaValue = 0.0
        stage.addSubview(web)

        let frame = targetFrame(for: initialSize, anchor: anchor, hostWindow: hostWindow)
        let panel = FloatingExtensionPanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.transient, .moveToActiveSpace]
        panel.contentView = stage
        panel.delegate = self
        panel.onCancel = { [weak self] in
            self?.close()
        }

        self.panel = panel
        self.stageView = stage
        self.web = web
        self.extensionID = context.uniqueIdentifier
        self.button = anchor
        self.parentWindow = hostWindow

        let page = PopupPage(web: web)
        self.page = page
        ExtensionManager.shared.controller.didOpenTab(page)

        stage.alphaValue = 0.0
        panel.orderFront(nil)
        panel.makeKey()

        web.load(URLRequest(url: url))
        installEventMonitor()
        follow()

        // Never leave popup hidden if an extension delays removing a loading class.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.revealIfNeeded()
        }
    }

    private func targetFrame(for size: NSSize, anchor: NSView?, hostWindow: NSWindow?) -> NSRect {
        let screenVisible = (hostWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        var x: CGFloat
        var y: CGFloat

        if let anchor, let anchorWin = anchor.window {
            let anchorInWin = anchor.convert(anchor.bounds, to: nil)
            let anchorScreen = anchorWin.convertToScreen(anchorInWin)
            let preferredLeft = hostWindow.map { $0.frame.minX + 10 } ?? anchorScreen.minX
            x = max(anchorScreen.minX, preferredLeft)
            y = anchorScreen.minY - 6 - size.height
            if y < screenVisible.minY + 8 {
                y = anchorScreen.maxY + 6
            }
        } else if let hostFrame = hostWindow?.frame {
            x = hostFrame.minX + 12
            y = hostFrame.maxY - 96 - size.height
        } else {
            x = screenVisible.midX - size.width / 2
            y = screenVisible.midY - size.height / 2
        }

        x = min(max(x, screenVisible.minX + 8), screenVisible.maxX - size.width - 8)
        y = min(max(y, screenVisible.minY + 8), screenVisible.maxY - size.height - 8)
        return NSRect(x: round(x), y: round(y), width: round(size.width), height: round(size.height))
    }

    private func installEventMonitor() {
        removeEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .leftMouseUp {
                if event.window === panel {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak panel] in
                        guard let self, let panel, self.panel === panel else { return }
                        self.measureAndResize()
                    }
                }
                return event
            }

            if event.window !== panel {
                if let button = self.button,
                   let buttonWin = button.window,
                   event.window === buttonWin,
                   let id = self.extensionID {
                    let pt = button.convert(event.locationInWindow, from: nil)
                    if button.bounds.contains(pt) {
                        self.closedByButton = (id, Date())
                    }
                }
                self.close()
            }
            return event
        }
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func revealIfNeeded() {
        guard !isRevealed, let stage = stageView, let web else { return }
        isRevealed = true
        web.alphaValue = 1.0
        stage.alphaValue = 1.0

        guard let layer = stage.layer else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if !reduceMotion {
            let bounds = stage.bounds
            let dx = bounds.width * 0.14
            let dy = bounds.height

            var initial = CATransform3DIdentity
            initial = CATransform3DTranslate(initial, dx, dy, 0)
            initial = CATransform3DScale(initial, 0.96, 0.96, 1.0)
            initial = CATransform3DTranslate(initial, -dx, -dy, 0)

            let scaleAnim = CABasicAnimation(keyPath: "transform")
            scaleAnim.fromValue = initial
            scaleAnim.toValue = CATransform3DIdentity
            scaleAnim.duration = 0.16
            scaleAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
            layer.add(scaleAnim, forKey: "emilPopoverScale")
        }

        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = 0.0
        opacityAnim.toValue = 1.0
        opacityAnim.duration = reduceMotion ? 0.12 : 0.14
        opacityAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
        layer.add(opacityAnim, forKey: "emilPopoverFade")
    }

    private func follow() {
        measureAndResize()
        for delay in [0.06, 0.14, 0.30, 0.60, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.measureAndResize()
            }
        }
    }

    func close() {
        let closing = panel
        forget()
        closing?.orderOut(nil)
        closing?.close()
    }

    private func forget() {
        removeEventMonitor()
        if let page {
            ExtensionManager.shared.controller.didCloseTab(page, windowIsClosing: false)
        }
        page = nil
        panel?.delegate = nil
        panel = nil
        stageView = nil
        web = nil
        extensionID = nil
        button = nil
        parentWindow = nil
        isRevealed = false
    }

    func closes(_ id: String) -> Bool {
        defer { closedByButton = nil }
        if panel != nil, extensionID == id {
            close()
            return true
        }
        guard let closed = closedByButton, closed.id == id else { return false }
        return Date().timeIntervalSince(closed.at) < 0.6
    }

    // MARK: - Intrinsic DOM Sizing & Surface Matching

    private func measureAndResize() {
        guard let web else { return }
        Task { @MainActor [weak self, weak web] in
            guard let self, let web, web === self.web else { return }
            let js = """
            (() => {
                const d = document.documentElement;
                const b = document.body;
                if (!d || !b) return null;
                if (b.classList.contains('loading') && getComputedStyle(b).visibility === 'hidden') {
                    return { loading: true };
                }

                const viewW = window.innerWidth || 0;
                const bRect = b.getBoundingClientRect();
                let maxChildR = 0;
                let maxChildB = 0;
                for (const el of b.children) {
                    const s = getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || s.position === 'fixed') continue;
                    const r = el.getBoundingClientRect();
                    if (r.width > 0 || r.height > 0) {
                        maxChildR = Math.max(maxChildR, r.right, el.scrollWidth);
                        maxChildB = Math.max(maxChildB, r.bottom, el.scrollHeight);
                    }
                }

                let contentW = b.scrollWidth;
                if (Math.abs(bRect.width - viewW) <= 1 && maxChildR >= 180 && maxChildR < viewW) {
                    contentW = maxChildR;
                } else if (bRect.width >= 180 && bRect.width < viewW) {
                    contentW = Math.max(bRect.width, maxChildR);
                }

                const contentH = Math.max(b.scrollHeight, maxChildB, bRect.height);
                const w = Math.min(720, Math.max(220, Math.ceil(contentW)));
                const h = Math.min(600, Math.max(80, Math.ceil(contentH)));

                let bg = getComputedStyle(b).backgroundColor;
                if (!bg || bg === 'rgba(0, 0, 0, 0)' || bg === 'transparent') {
                    bg = getComputedStyle(d).backgroundColor;
                }
                return { w, h, bg };
            })()
            """
            guard let dict = try? await web.evaluateJavaScript(js) as? [String: Any] else { return }
            if dict["loading"] as? Bool == true { return }

            if let bgStr = dict["bg"] as? String, let color = Self.parseCSSColor(bgStr) {
                self.stageView?.layer?.backgroundColor = color.cgColor
                web.underPageBackgroundColor = color
            }

            guard let w = (dict["w"] as? NSNumber)?.doubleValue,
                  let h = (dict["h"] as? NSNumber)?.doubleValue else { return }
            self.apply(NSSize(width: w, height: h))
            self.revealIfNeeded()
        }
    }

    private func apply(_ size: NSSize) {
        guard let panel else { return }
        if abs(size.width - currentSize.width) > 1 || abs(size.height - currentSize.height) > 1 {
            currentSize = size
            let currentFrame = panel.frame
            let screenVisible = (panel.screen ?? parentWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            // Keep top-left corner anchored below the trigger button when resizing.
            var nextX = currentFrame.minX
            var nextY = currentFrame.maxY - size.height
            nextX = min(max(nextX, screenVisible.minX + 8), screenVisible.maxX - size.width - 8)
            nextY = min(max(nextY, screenVisible.minY + 8), screenVisible.maxY - size.height - 8)
            let nextFrame = NSRect(x: round(nextX), y: round(nextY), width: round(size.width), height: round(size.height))

            if isRevealed {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.15
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
                    panel.animator().setFrame(nextFrame, display: true)
                }
            } else {
                panel.setFrame(nextFrame, display: true)
            }
        }
        if let id = extensionID {
            ExtensionPopup.lastSize[id] = size
        }
    }

    private static func parseCSSColor(_ raw: String) -> NSColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("rgb(") || trimmed.hasPrefix("rgba("),
              let open = trimmed.firstIndex(of: "("),
              let close = trimmed.lastIndex(of: ")") else { return nil }
        let parts = trimmed[trimmed.index(after: open)..<close]
            .split(separator: ",")
            .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 3 else { return nil }
        let alpha = parts.count >= 4 ? parts[3] : 1.0
        guard alpha > 0.2 else { return nil }
        return NSColor(srgbRed: parts[0] / 255.0, green: parts[1] / 255.0, blue: parts[2] / 255.0, alpha: alpha)
    }

    // MARK: - Delegates

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        close()
    }

    func webViewDidClose(_ webView: WKWebView) { close() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { follow() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.targetFrame?.isMainFrame != false else {
            return decisionHandler(.allow)
        }
        guard let url = navigationAction.request.url else {
            return decisionHandler(.cancel)
        }
        let isOwnExtension = (url.scheme == ExtensionManager.scheme || url.scheme == "webkit-extension") && url.host == extensionID
        if isOwnExtension {
            return decisionHandler(.allow)
        }
        if url.scheme == "http" || url.scheme == "https" {
            ExtensionManager.shared.store?.newTab(url: url, select: true)
            close()
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let id = extensionID,
           let extContext = ExtensionManager.shared.contexts[id],
           windowFeatures.width != nil || windowFeatures.height != nil {
            let w = CGFloat(windowFeatures.width?.doubleValue ?? 400)
            let h = CGFloat(windowFeatures.height?.doubleValue ?? 600)
            let reqFrame = CGRect(x: .nan, y: .nan, width: max(280, w), height: max(240, h))
            let returnWin = parentWindow ?? NSApp.keyWindow
            if let popWin = ExtensionPopupWindow(
                requestedFrame: reqFrame,
                webConfiguration: configuration,
                extensionContext: extContext,
                manager: ExtensionManager.shared,
                returnWindow: returnWin
            ) {
                popWin.present(urls: [], focused: true)
                close()
                return popWin.webView
            }
        }
        if let url = action.request.url {
            let isOwnExtension = (url.scheme == ExtensionManager.scheme || url.scheme == "webkit-extension") && url.host == extensionID
            ExtensionManager.shared.store?.newTab(url: url, configuration: isOwnExtension ? configuration : nil, select: true)
        }
        close()
        return nil
    }
}

/// Represents the popup page as an official tab belonging to the window in WebKit.
@MainActor
final class PopupPage: NSObject, WKWebExtensionTab {
    weak var web: WKWebView?

    init(web: WKWebView) {
        self.web = web
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        ExtensionManager.shared.activeExtensionWindow ?? ExtensionManager.shared.currentWindow
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        NSNotFound
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        web
    }

    func title(for context: WKWebExtensionContext) -> String? {
        web?.title
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        web?.url
    }

    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool {
        !(web?.isLoading ?? false)
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        false
    }

    func close(for context: WKWebExtensionContext) async throws {
        ExtensionPopup.shared.close()
    }
}
