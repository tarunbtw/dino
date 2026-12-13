//
//  ExtensionTab.swift
//  dino
//
//  Created by tarun on 10/12/26.
//

import AppKit
import WebKit

/// Adapter conforming to Apple's `WKWebExtensionTab` protocol.
/// Connects a Dino `Tab` instance to the WebKit extension runtime.
@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    weak var tab: Tab?
    unowned let manager: ExtensionManager

    init(tab: Tab, manager: ExtensionManager) {
        self.tab = tab
        self.manager = manager
        super.init()
    }

    private var owningStore: BrowserStore? {
        guard let tab else { return manager.store }
        return manager.store(for: tab)
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        guard let tab else { return manager.activeExtensionWindow ?? manager.currentWindow }
        return manager.window(for: tab)
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        guard let tab, let store = owningStore else { return NSNotFound }
        return store.tabs.filter { !$0.isIncognito && !$0.isGhost }.firstIndex(where: { $0.id == tab.id }) ?? NSNotFound
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        tab?.webViewIfLoaded
    }

    func title(for context: WKWebExtensionContext) -> String? {
        tab?.title
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        tab?.url
    }

    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool {
        !(tab?.isLoading ?? false)
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        tab?.id == owningStore?.activeTabId
    }

    func isPinned(for context: WKWebExtensionContext) -> Bool {
        tab?.isPinned ?? false
    }

    func isPlayingAudio(for context: WKWebExtensionContext) -> Bool {
        tab?.isPlayingAudio ?? false
    }

    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool {
        guard let tab,
              !tab.isIncognito,
              !tab.isGhost,
              !tab.isInternalPage,
              tab.id == owningStore?.activeTabId,
              let scheme = tab.url?.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }

    func activate(for context: WKWebExtensionContext) async throws {
        guard let tab else { return }
        owningStore?.selectTab(id: tab.id)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws {
        guard let tab else { return }
        tab.load(url: url)
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        tab?.reload()
    }

    func goBack(for context: WKWebExtensionContext) async throws {
        tab?.goBack()
    }

    func goForward(for context: WKWebExtensionContext) async throws {
        tab?.goForward()
    }

    func close(for context: WKWebExtensionContext) async throws {
        guard let tab else { return }
        owningStore?.closeTab(id: tab.id)
    }
}
