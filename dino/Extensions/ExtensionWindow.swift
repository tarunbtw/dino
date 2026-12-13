//
//  ExtensionWindow.swift
//  dino
//
//  Created by tarun on 10/12/26.
//

import AppKit
import WebKit

/// Adapter conforming to Apple's `WKWebExtensionWindow` protocol.
/// Represents a live Dino browser window (multi-window aware) to the WebKit extension runtime.
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    let windowId: UUID
    unowned let manager: ExtensionManager
    weak var boundStore: BrowserStore?
    weak var nsWindow: NSWindow?

    init(windowId: UUID = UUID(), manager: ExtensionManager, store: BrowserStore? = nil, nsWindow: NSWindow? = nil) {
        self.windowId = windowId
        self.manager = manager
        self.boundStore = store
        self.nsWindow = nsWindow
        super.init()
    }

    private var resolvedStore: BrowserStore? {
        boundStore ?? manager.store
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        guard let store = resolvedStore else { return [] }
        return store.tabs.filter { !$0.isIncognito && !$0.isGhost }.compactMap { manager.adapter(for: $0) }
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        guard let store = resolvedStore,
              let activeTab = store.activeTab,
              !activeTab.isIncognito,
              !activeTab.isGhost else { return nil }
        return manager.adapter(for: activeTab)
    }

    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType {
        .normal
    }

    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        if let nsWindow {
            if nsWindow.styleMask.contains(.fullScreen) { return .fullscreen }
            if nsWindow.isMiniaturized { return .minimized }
            if nsWindow.isZoomed { return .maximized }
        }
        return .normal
    }

    func isPrivate(for context: WKWebExtensionContext) -> Bool {
        false
    }

    func isFocused(for context: WKWebExtensionContext) -> Bool {
        if let nsWindow {
            return nsWindow.isKeyWindow || (ExtensionPopup.shared.isUp && manager.activeExtensionWindow === self)
        }
        return manager.activeExtensionWindow === self
    }

    func frame(for context: WKWebExtensionContext) -> CGRect {
        nsWindow?.frame ?? NSRect(x: 0, y: 0, width: 1180, height: 780)
    }

    func focus(for context: WKWebExtensionContext) async throws {
        if let nsWindow {
            nsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            manager.didFocusWindow(for: resolvedStore, nsWindow: nsWindow)
        }
    }

    func close(for context: WKWebExtensionContext) async throws {
        nsWindow?.performClose(nil)
    }
}
