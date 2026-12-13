//
//  ExtensionManager.swift
//  dino
//
//  Created by tarun on 10/12/26.
//

import AppKit
import SwiftUI
import WebKit
import Combine

/// Central coordinator for WebExtensions in Dino.
/// Manages WKWebExtensionController, extension lifecycles, CRX installation, and delegate events.
@MainActor
final class ExtensionManager: NSObject, ObservableObject {
    static let shared = ExtensionManager()

    /// Custom URL scheme for extensions (e.g. chrome-extension://<id>/).
    static let scheme = "chrome-extension"

    /// Application Support/dino/Extensions/ directory.
    static var extensionsFolder: URL {
        FileManager.dinoApplicationSupportDirectory.appendingPathComponent("Extensions", isDirectory: true)
    }

    /// Derived cache directory holding prepared copies so user-owned unpacked folders stay untouched.
    static var preparedFolder: URL {
        extensionsFolder.appendingPathComponent(".prepared", isDirectory: true)
    }

    private static var listFileURL: URL {
        extensionsFolder.appendingPathComponent("installed.json")
    }

    let controller: WKWebExtensionController

    @Published private(set) var installed: [InstalledExtension] = []
    @Published private(set) var contexts: [String: WKWebExtensionContext] = [:]
    @Published private(set) var actionsChanged: Int = 0
    @Published private(set) var busy: String? = nil
    private var lastLoadError: String? = nil

    /// Active browser store reference.
    weak var store: BrowserStore?

    private var adapters: [UUID: ExtensionTab] = [:]
    private weak var previousActiveTab: ExtensionTab?
    private var hasNotifiedOpenWindow = false
    private var browserWindows: [UUID: ExtensionWindow] = [:]
    private(set) var popupWindows: [ExtensionPopupWindow] = []
    var anchors: [String: WeakView] = [:]
    lazy var currentWindow: ExtensionWindow = ExtensionWindow(manager: self)

    var activeExtensionWindow: ExtensionWindow? {
        if let activeStore = store {
            return browserWindows[activeStore.windowId] ?? currentWindow
        }
        return browserWindows.values.first ?? currentWindow
    }

    func store(for tab: Tab) -> BrowserStore? {
        AppWindowCoordinator.shared.allStores.first(where: { $0.tabs.contains(where: { $0.id == tab.id }) }) ?? store
    }

    func window(for tab: Tab) -> ExtensionWindow? {
        if let s = store(for: tab), let w = browserWindows[s.windowId] {
            return w
        }
        return activeExtensionWindow ?? currentWindow
    }

    func registerPopupWindow(_ popup: ExtensionPopupWindow) {
        if !popupWindows.contains(where: { $0 === popup }) {
            popupWindows.append(popup)
        }
    }

    func unregisterPopupWindow(_ popup: ExtensionPopupWindow) {
        popupWindows.removeAll { $0 === popup }
    }

    /// Finds the NSView anchor for an extension's button, scoping by active window first.
    func anchor(for id: String) -> NSView? {
        if let activeId = AppWindowCoordinator.shared.activeWindowId,
           let scoped = anchors["\(activeId.uuidString):\(id)"]?.view,
           scoped.window != nil {
            return scoped
        }
        let own = anchors[id]?.view
        return own?.window != nil ? own : anchors["extensions_menu_anchor"]?.view
    }

    private override init() {
        WKWebExtension.MatchPattern.registerCustomURLScheme(ExtensionManager.scheme)
        let config = WKWebExtensionController.Configuration.default()
        self.controller = WKWebExtensionController(configuration: config)
        super.init()
        self.controller.delegate = self
        loadPersistedList()
    }

    /// Attaches the shared extension controller to a tab's WKWebViewConfiguration.
    func attach(_ configuration: WKWebViewConfiguration) {
        configuration.webExtensionController = controller
    }

    /// Obtains or creates the ExtensionTab adapter for a visible, non-incognito browser tab.
    func adapter(for tab: Tab) -> ExtensionTab? {
        guard !tab.isIncognito && !tab.isGhost else { return nil }
        if let existing = adapters[tab.id] {
            return existing
        }
        let created = ExtensionTab(tab: tab, manager: self)
        adapters[tab.id] = created
        return created
    }

    func didOpenTab(_ tab: Tab) {
        guard let tabAdapter = adapter(for: tab) else { return }
        controller.didOpenTab(tabAdapter)
    }

    func didCloseTab(id: UUID) {
        if let existing = adapters[id] {
            if previousActiveTab === existing {
                previousActiveTab = nil
            }
            controller.didCloseTab(existing, windowIsClosing: false)
            adapters.removeValue(forKey: id)
        }
    }

    func didActivateTab(_ tab: Tab) {
        guard let tabAdapter = adapter(for: tab) else { return }
        let prev = previousActiveTab
        previousActiveTab = tabAdapter
        controller.didActivateTab(tabAdapter, previousActiveTab: prev === tabAdapter ? nil : prev)
    }

    /// Notifies the extension controller that tab properties (URL, title, loading) changed.
    func tabDidChange(_ tab: Tab, properties: WKWebExtension.TabChangedProperties) {
        guard !tab.isIncognito && !tab.isGhost else { return }
        if let adapter = adapters[tab.id] {
            controller.didChangeTabProperties(properties, for: adapter)
        }
    }

    func didFocusWindow() {
        if let activeStore = store {
            let extWin = browserWindows[activeStore.windowId] ?? {
                let created = ExtensionWindow(
                    windowId: activeStore.windowId,
                    manager: self,
                    store: activeStore,
                    nsWindow: AppWindowCoordinator.shared.window(for: activeStore.windowId)
                )
                browserWindows[activeStore.windowId] = created
                controller.didOpenWindow(created)
                return created
            }()
            controller.didFocusWindow(extWin)
            return
        }
        if !hasNotifiedOpenWindow {
            hasNotifiedOpenWindow = true
            controller.didOpenWindow(currentWindow)
        }
        controller.didFocusWindow(currentWindow)
    }

    func didFocusWindow(for store: BrowserStore?, nsWindow: NSWindow? = nil) {
        if let store {
            self.store = store
            let extWin = browserWindows[store.windowId] ?? {
                let created = ExtensionWindow(windowId: store.windowId, manager: self, store: store, nsWindow: nsWindow)
                browserWindows[store.windowId] = created
                controller.didOpenWindow(created)
                return created
            }()
            if let nsWindow {
                extWin.nsWindow = nsWindow
            }
            controller.didFocusWindow(extWin)
            return
        }
        didFocusWindow()
    }

    func didCloseWindow() {
        guard hasNotifiedOpenWindow else { return }
        hasNotifiedOpenWindow = false
        controller.didCloseWindow(currentWindow)
    }

    func didCloseWindow(windowId: UUID) {
        if let closedWin = browserWindows.removeValue(forKey: windowId) {
            controller.didCloseWindow(closedWin)
        }
        if let next = AppWindowCoordinator.shared.activeStore {
            self.store = next
            didFocusWindow(for: next, nsWindow: AppWindowCoordinator.shared.window(for: next.windowId))
        } else {
            self.store = nil
            didCloseWindow()
        }
    }

    // MARK: - Startup & Lifecycle

    /// Loads all enabled extensions on application startup, then registers open non-incognito tabs.
    func start(with store: BrowserStore) {
        self.store = store
        didFocusWindow()
        Task {
            for item in installed where item.enabled {
                _ = await load(item)
            }
            for tab in store.tabs where !tab.isIncognito && !tab.isGhost {
                didOpenTab(tab)
            }
            if let active = store.activeTab {
                didActivateTab(active)
            }
        }
    }

    /// Chromium-only permission APIs not supported by WebKit.
    private static let unsupportedAPIs: Set<String> = [
        "debugger", "tabCapture", "desktopCapture", "cast",
        "enterprise.platformKeys", "enterprise.deviceAttributes",
        "vpnProvider", "printing", "ttsEngine",
        "hid", "usb", "serial"
    ]

    /// Inspects manifest.json for Chromium-only APIs in `permissions` and `optional_permissions`.
    static func compatibilityWarnings(in folder: URL) -> [String] {
        let manifestURL = folder.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let declared = (json["permissions"] as? [String] ?? []) + (json["optional_permissions"] as? [String] ?? [])
        var seen = Set<String>()
        return declared.filter { unsupportedAPIs.contains($0) && seen.insert($0).inserted }
    }

    /// Loads an extension from its staged directory, automatically enabling declared permissions on first setup
    /// and initializing its background service worker / DNR rulesets immediately.
    func load(_ item: InstalledExtension, promptInstallConsent: Bool = false) async -> Bool {
        lastLoadError = nil
        let rawFolder = ExtensionManager.extensionsFolder.appendingPathComponent(item.id, isDirectory: true)
        guard FileManager.default.fileExists(atPath: rawFolder.path) else {
            lastLoadError = "Extension files are missing on disk."
            return false
        }

        let warnings = ExtensionManager.compatibilityWarnings(in: rawFolder)
        if !warnings.isEmpty {
            NSLog("[dino-ext] %@ (%@) declares unsupported Chromium-only APIs: %@", item.name, item.id, warnings.joined(separator: ", "))
        }
        if let idx = installed.firstIndex(where: { $0.id == item.id }), installed[idx].compatibilityWarnings != warnings {
            installed[idx].compatibilityWarnings = warnings
            save()
        }

        let preparedFolder = ExtensionManager.preparedFolder.appendingPathComponent(item.id, isDirectory: true)
        do {
            try await Task.detached(priority: .userInitiated) {
                try ExtensionShims.prepareStagedCopy(from: rawFolder, into: preparedFolder)
            }.value
        } catch {
            lastLoadError = error.localizedDescription
            NSLog("[Dino Extensions] Failed preparing %@: %@", item.id, error.localizedDescription)
            return false
        }

        do {
            let extensionObj = try await WKWebExtension(resourceBaseURL: preparedFolder)
            ensureDefaultGrantsIfNeeded(for: extensionObj, item: item, force: promptInstallConsent)
            let context = WKWebExtensionContext(for: extensionObj)
            context.uniqueIdentifier = item.id
            context.isInspectable = true

            if let stable = URL(string: "\(ExtensionManager.scheme)://\(item.id)/") {
                context.baseURL = stable
            }

            // Apply explicitly approved permissions and host patterns.
            let approvedPerms = Self.approvedPermissionSet(for: item.id)
            for permission in extensionObj.requestedPermissions where approvedPerms.contains(permission.rawValue) {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            context.setPermissionStatus(.grantedExplicitly, for: .nativeMessaging)

            let approvedHosts = Self.approvedPatternSet(for: item.id)
            for pattern in extensionObj.allRequestedMatchPatterns where approvedHosts.contains(pattern.string) {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }

            if let ownChrome = try? WKWebExtension.MatchPattern(string: "\(ExtensionManager.scheme)://\(item.id)/*") {
                context.setPermissionStatus(.grantedExplicitly, for: ownChrome)
            }
            if let ownWebkit = try? WKWebExtension.MatchPattern(string: "webkit-extension://\(item.id)/*") {
                context.setPermissionStatus(.grantedExplicitly, for: ownWebkit)
            }
            for string in ["file:///*", "file://*/*"] {
                if let files = try? WKWebExtension.MatchPattern(string: string) {
                    context.setPermissionStatus(.deniedExplicitly, for: files)
                }
            }
            if let own = try? WKWebExtension.MatchPattern(string: "https://\(item.id).chromiumapp.org/*") {
                context.setPermissionStatus(.grantedExplicitly, for: own)
            }

            try controller.load(context)
            contexts[item.id] = context
            actionsChanged += 1
            try? await context.loadBackgroundContent()
            return true
        } catch {
            lastLoadError = error.localizedDescription
            NSLog("[Dino Extensions] Failed to load %@: %@", item.id, error.localizedDescription)
            return false
        }
    }

    /// Unloads an extension from WebKit without disturbing unrelated popups.
    func unload(id: String) {
        guard let context = contexts[id] else { return }
        if ExtensionPopup.shared.extensionID == id {
            ExtensionPopup.shared.close()
        }
        for pop in popupWindows where pop.extensionID == id {
            pop.window.close()
        }
        ExtensionOffscreen.close(for: id)
        ExtensionShims.purgeState(for: id)
        try? controller.unload(context)
        contexts.removeValue(forKey: id)
        actionsChanged += 1
    }

    // MARK: - User Operations

    /// Installs an extension from a Chrome Web Store link or raw 32-letter ID.
    func installFromWebStore(idOrURL: String) async throws {
        guard let id = CrxDownloader.extractID(from: idOrURL) else {
            throw CrxDownloader.DownloadError.invalidIDOrURL
        }

        busy = "Installing..."
        defer { busy = nil }

        unload(id: id)
        try? FileManager.default.removeItem(at: ExtensionManager.preparedFolder.appendingPathComponent(id, isDirectory: true))

        let targetFolder = ExtensionManager.extensionsFolder.appendingPathComponent(id, isDirectory: true)
        var installedExt = try await CrxDownloader.downloadAndUnpack(id: id, destinationFolder: targetFolder)
        installedExt.compatibilityWarnings = ExtensionManager.compatibilityWarnings(in: targetFolder)

        installed.removeAll(where: { $0.id == id })
        installed.append(installedExt)
        save()

        guard await load(installedExt, promptInstallConsent: true) else {
            let reason = lastLoadError ?? "Failed to load extension into WebKit."
            remove(id: id)
            throw ExtensionLoadError.loadFailed(reason)
        }
    }

    private enum ExtensionLoadError: LocalizedError {
        case loadFailed(String)
        var errorDescription: String? {
            switch self {
            case .loadFailed(let msg): return msg
            }
        }
    }

    /// Loads an unpacked developer extension folder without mutating the user's source directory.
    func installUnpacked(folderURL: URL) async throws {
        busy = "Loading..."
        defer { busy = nil }

        let id = CrxDownloader.unpackedID(for: folderURL)
        unload(id: id)
        try? FileManager.default.removeItem(at: ExtensionManager.preparedFolder.appendingPathComponent(id, isDirectory: true))

        var installedExt = try await CrxDownloader.installUnpacked(folderURL: folderURL, destinationFolder: ExtensionManager.extensionsFolder)
        let targetDir = ExtensionManager.extensionsFolder.appendingPathComponent(installedExt.id, isDirectory: true)
        installedExt.compatibilityWarnings = ExtensionManager.compatibilityWarnings(in: targetDir)

        installed.removeAll(where: { $0.id == installedExt.id })
        installed.append(installedExt)
        save()

        guard await load(installedExt, promptInstallConsent: true) else {
            let reason = lastLoadError ?? "Failed to load extension into WebKit."
            remove(id: installedExt.id)
            throw ExtensionLoadError.loadFailed(reason)
        }
    }

    /// Toggles an extension enabled/disabled.
    func toggleEnabled(id: String) {
        guard let index = installed.firstIndex(where: { $0.id == id }) else { return }
        installed[index].enabled.toggle()
        let isNowEnabled = installed[index].enabled
        save()

        if isNowEnabled {
            let item = installed[index]
            Task { _ = await load(item) }
        } else {
            unload(id: id)
        }
    }

    /// Toggles whether an extension is pinned to the top toolbar.
    func togglePinned(id: String) {
        guard let index = installed.firstIndex(where: { $0.id == id }) else { return }
        installed[index].pinned.toggle()
        save()
        actionsChanged += 1
    }

    /// Uninstalls, revokes stored grants, and deletes an extension and its prepared cache completely.
    func remove(id: String) {
        unload(id: id)
        installed.removeAll(where: { $0.id == id })
        save()

        Self.clearStoredPermissions(for: id)

        let rawFolder = ExtensionManager.extensionsFolder.appendingPathComponent(id, isDirectory: true)
        let prepared = ExtensionManager.preparedFolder.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: rawFolder)
        try? FileManager.default.removeItem(at: prepared)
    }

    // MARK: - Granular Permission Persistence

    private static func permKey(_ id: String) -> String { "dino.extension.perms.\(id)" }
    private static func patternKey(_ id: String) -> String { "dino.extension.patterns.\(id)" }
    private static func shimPermKey(_ id: String) -> String { "dino.extension.shimPerms.\(id)" }
    private static func configuredKey(_ id: String) -> String { "dino.extension.configured.\(id)" }

    static func approvedPermissionSet(for id: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: permKey(id)) ?? [])
    }

    static func approvedPatternSet(for id: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: patternKey(id)) ?? [])
    }

    func hasAllHostPermissions(for id: String) -> Bool {
        guard let context = contexts[id] else { return false }
        let approved = Self.approvedPatternSet(for: id)
        let patterns = context.webExtension.allRequestedMatchPatterns
        return !patterns.isEmpty && patterns.allSatisfy { approved.contains($0.string) }
    }

    func hasRequestedHostPermissions(for id: String) -> Bool {
        guard let context = contexts[id] else { return false }
        return !context.webExtension.allRequestedMatchPatterns.isEmpty
    }

    func setAllHostPermissions(_ granted: Bool, for id: String) {
        guard let context = contexts[id] else { return }
        let patterns = context.webExtension.allRequestedMatchPatterns
        if granted {
            Self.addApprovedPatterns(patterns.map(\.string), for: id)
            for pattern in patterns {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
        } else {
            UserDefaults.standard.removeObject(forKey: Self.patternKey(id))
            for pattern in patterns {
                context.setPermissionStatus(.unknown, for: pattern)
            }
        }
        actionsChanged += 1
    }

    private func ensureDefaultGrantsIfNeeded(for ext: WKWebExtension, item: InstalledExtension, force: Bool) {
        let key = Self.configuredKey(item.id)
        guard force || !UserDefaults.standard.bool(forKey: key) else { return }
        let perms = ext.requestedPermissions.map(\.rawValue)
        let patterns = ext.allRequestedMatchPatterns.map(\.string)
        if !perms.isEmpty {
            Self.addApprovedPermissions(perms, for: item.id)
        }
        if !patterns.isEmpty {
            Self.addApprovedPatterns(patterns, for: item.id)
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    private static func humanReadablePermissions(_ rawPerms: [String]) -> [String] {
        let labels: [String: String] = [
            "activeTab": "Access the active tab when you click it",
            "cookies": "Read and manage site cookies",
            "tabs": "See open tab titles and addresses",
            "clipboardWrite": "Copy text to your clipboard",
            "clipboardRead": "Read text from your clipboard",
            "webNavigation": "Observe page navigation events",
            "webRequest": "Inspect and filter network requests",
            "declarativeNetRequest": "Block or filter network requests",
            "declarativeNetRequestFeedback": "See blocked request counts",
            "declarativeNetRequestWithHostAccess": "Filter requests on allowed sites",
            "scripting": "Modify webpage content and styles",
            "bookmarks": "Read and organize your bookmarks",
            "history": "Read your browsing history",
            "downloads": "Manage browser downloads",
            "notifications": "Show system notifications",
            "contextMenus": "Add right-click menu items",
            "menus": "Add menu items"
        ]
        let hidden: Set<String> = ["nativeMessaging", "alarms", "storage", "unlimitedStorage", "offscreen"]
        var seen = Set<String>()
        return rawPerms.compactMap { perm -> String? in
            if hidden.contains(perm) { return nil }
            let text = labels[perm] ?? perm
            return seen.insert(text).inserted ? text : nil
        }
    }

    static func addApprovedPermissions(_ perms: [String], for id: String) {
        var current = approvedPermissionSet(for: id)
        current.formUnion(perms)
        UserDefaults.standard.set(Array(current).sorted(), forKey: permKey(id))
    }

    static func addApprovedPatterns(_ patterns: [String], for id: String) {
        var current = approvedPatternSet(for: id)
        current.formUnion(patterns)
        UserDefaults.standard.set(Array(current).sorted(), forKey: patternKey(id))
    }

    static func clearStoredPermissions(for id: String) {
        UserDefaults.standard.removeObject(forKey: permKey(id))
        UserDefaults.standard.removeObject(forKey: patternKey(id))
        UserDefaults.standard.removeObject(forKey: shimPermKey(id))
        UserDefaults.standard.removeObject(forKey: configuredKey(id))
        UserDefaults.standard.removeObject(forKey: "dino.extension.approved.\(id)")
        UserDefaults.standard.removeObject(forKey: "dino.extension.matches.approved.\(id)")
    }

    func approvedShimPermissions(for id: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.shimPermKey(id)) ?? [])
    }

    func requestShimPermissions(_ requested: [String], for context: WKWebExtensionContext) async -> Bool {
        let id = context.uniqueIdentifier
        let missing = requested.filter { !approvedShimPermissions(for: id).contains($0) }
        if missing.isEmpty { return true }
        let extName = context.webExtension.displayName ?? id
        let alert = NSAlert()
        alert.messageText = "Allow \"\(extName)\" additional permissions?"
        alert.informativeText = "Requested permissions:\n\(missing.joined(separator: ", "))"
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Deny")
        alert.alertStyle = .informational
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        var updated = approvedShimPermissions(for: id)
        updated.formUnion(missing)
        UserDefaults.standard.set(Array(updated).sorted(), forKey: Self.shimPermKey(id))
        return true
    }

    func removeShimPermissions(_ removed: [String], for id: String) {
        var updated = approvedShimPermissions(for: id)
        updated.subtract(removed)
        UserDefaults.standard.set(Array(updated).sorted(), forKey: Self.shimPermKey(id))
    }

    /// Opens an extension's options page in a new browser tab.
    func openOptionsPage(for id: String) {
        guard let context = contexts[id] else { return }
        if let url = context.optionsPageURL {
            store?.newTab(url: url, configuration: context.webViewConfiguration, select: true)
        } else if let ext = installed.first(where: { $0.id == id }),
                  let optionsPath = ext.optionsPath,
                  let url = URL(string: optionsPath, relativeTo: context.baseURL) {
            store?.newTab(url: url, configuration: context.webViewConfiguration, select: true)
        }
    }

    /// Obtains the specialized WKWebViewConfiguration for an extension URL if loaded.
    func configuration(for url: URL?) -> WKWebViewConfiguration? {
        guard let url, let host = url.host,
              url.scheme == ExtensionManager.scheme || url.scheme == "webkit-extension" else {
            return nil
        }
        return contexts[host]?.webViewConfiguration
    }

    /// Activates an extension: runs WebKit's action gesture (which grants activeTab and opens declared popups)
    /// and falls back to dynamically shimmed popups if none was declared in manifest.json.
    func activate(_ id: String) {
        guard let context = contexts[id] else { return }
        if ExtensionPopup.shared.closes(id) { return }

        let activeAdapter = store?.activeTab.flatMap { adapter(for: $0) }
        context.performAction(for: activeAdapter)

        let manifest = context.webExtension.manifest
        let action = (manifest["action"] ?? manifest["browser_action"]) as? [String: Any]
        let hasManifestPopup = (action?["default_popup"] as? String)?.isEmpty == false
        if !hasManifestPopup, let url = ExtensionManager.popupURL(for: context) {
            ExtensionPopup.shared.show(url, for: context, from: anchor(for: id))
        }
    }

    /// Resolves the declared or dynamically updated popup URL for an extension's action.
    static func popupURL(for context: WKWebExtensionContext) -> URL? {
        if let overridePath = ExtensionShims.popups[context.uniqueIdentifier], !overridePath.isEmpty {
            return URL(string: overridePath, relativeTo: context.baseURL)?.absoluteURL
        }
        let manifest = context.webExtension.manifest
        let action = (manifest["action"] ?? manifest["browser_action"]) as? [String: Any]
        if let path = action?["default_popup"] as? String, !path.isEmpty {
            return URL(string: path, relativeTo: context.baseURL)?.absoluteURL
        }
        return nil
    }

    /// Resolves a fallback page (e.g. home.html, onboarding.html, popup.html) if an extension opens a bare scheme URL
    static func defaultPage(for context: WKWebExtensionContext) -> String? {
        let folder = ExtensionManager.extensionsFolder.appendingPathComponent(context.uniqueIdentifier, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("home.html").path) {
            return "home.html"
        }
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("onboarding.html").path) {
            return "onboarding.html"
        }
        let manifest = context.webExtension.manifest
        let action = (manifest["action"] ?? manifest["browser_action"]) as? [String: Any]
        if let popup = action?["default_popup"] as? String, !popup.isEmpty {
            return popup
        }
        if let sidePanel = manifest["side_panel"] as? [String: Any],
           let path = sidePanel["default_path"] as? String, !path.isEmpty {
            return path
        }
        return "popup.html"
    }

    /// Resolves the absolute URL for an extension's default page (home.html, onboarding.html, popup.html).
    static func defaultPageURL(for context: WKWebExtensionContext) -> URL? {
        guard let page = defaultPage(for: context) else { return nil }
        return URL(string: page, relativeTo: context.baseURL)?.absoluteURL
    }

    // MARK: - Persistence

    private func save() {
        try? FileManager.default.createDirectory(at: ExtensionManager.extensionsFolder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(installed) {
            try? data.write(to: ExtensionManager.listFileURL, options: .atomic)
        }
    }

    private func loadPersistedList() {
        if let data = try? Data(contentsOf: ExtensionManager.listFileURL),
           let list = try? JSONDecoder().decode([InstalledExtension].self, from: data) {
            self.installed = list
        }
    }
}

/// A weak reference to an NSView for anchor positioning.
@MainActor
final class WeakView {
    weak var view: NSView?
    init(_ view: NSView) {
        self.view = view
    }
}

// MARK: - WKWebExtensionControllerDelegate
extension ExtensionManager: WKWebExtensionControllerDelegate {
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        var result: [any WKWebExtensionWindow] = AppWindowCoordinator.shared.allStores.compactMap { store in
            browserWindows[store.windowId]
        }
        if result.isEmpty {
            result.append(currentWindow)
        }
        result.append(contentsOf: popupWindows)
        return result
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        if let keyPop = popupWindows.first(where: { $0.window.isKeyWindow }) {
            return keyPop
        }
        return activeExtensionWindow ?? currentWindow
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        let targetStore = (configuration.window as? ExtensionWindow)?.boundStore ?? store
        guard let targetStore else { return nil }
        let url = Self.resolveExtensionURL(configuration.url, for: extensionContext)
        let newTab = targetStore.newTab(url: url, configuration: extensionContext.webViewConfiguration, select: configuration.shouldBeActive)
        return adapter(for: newTab)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionWindow)? {
        let urls = configuration.tabURLs.isEmpty ? [URL(string: "about:blank")!] : configuration.tabURLs
        let resolvedURLs = urls.map { Self.resolveExtensionURL($0, for: extensionContext) }

        if configuration.windowType == .popup {
            let returnWin = AppWindowCoordinator.shared.activeStore.flatMap {
                AppWindowCoordinator.shared.window(for: $0.windowId)
            } ?? NSApp.keyWindow
            if let popupWin = ExtensionPopupWindow(
                configuration: configuration,
                extensionContext: extensionContext,
                manager: self,
                returnWindow: returnWin
            ) {
                popupWin.present(urls: resolvedURLs, focused: configuration.shouldBeFocused)
                return popupWin
            }
        }

        if AppWindowCoordinator.shared.onOpenWindowRequested != nil {
            let newWindowId = AppWindowCoordinator.shared.requestNewWindow()
            let newStore = AppWindowCoordinator.shared.store(for: newWindowId)
            for (idx, url) in resolvedURLs.enumerated() {
                _ = newStore.newTab(url: url, configuration: extensionContext.webViewConfiguration, select: idx == 0)
            }
            let extWin = browserWindows[newWindowId] ?? ExtensionWindow(
                windowId: newWindowId,
                manager: self,
                store: newStore,
                nsWindow: AppWindowCoordinator.shared.window(for: newWindowId)
            )
            browserWindows[newWindowId] = extWin
            return extWin
        }

        guard let store else { return nil }
        for (idx, url) in resolvedURLs.enumerated() {
            store.newTab(url: url, configuration: extensionContext.webViewConfiguration, select: idx == 0)
        }
        return activeExtensionWindow ?? currentWindow
    }

    private static func resolveExtensionURL(_ input: URL?, for extensionContext: WKWebExtensionContext) -> URL {
        let raw = input ?? URL(string: "about:blank")!
        if raw.scheme == nil || raw.scheme?.isEmpty == true {
            if let resolved = URL(string: raw.relativeString, relativeTo: extensionContext.baseURL)?.absoluteURL {
                return resolved
            }
        } else if raw.scheme == ExtensionManager.scheme && (raw.path.isEmpty || raw.path == "/") {
            if let fallback = ExtensionManager.defaultPageURL(for: extensionContext) {
                return fallback
            }
        }
        return raw
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        presentActionPopup action: WKWebExtension.Action,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let url = ExtensionManager.popupURL(for: extensionContext) ?? action.popupWebView?.url
        action.closePopup()
        if let url {
            ExtensionPopup.shared.show(url, for: extensionContext, from: anchor(for: extensionContext.uniqueIdentifier))
        }
        completionHandler(nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        sendMessage message: Any,
        toApplicationWithIdentifier applicationIdentifier: String?,
        for extensionContext: WKWebExtensionContext
    ) async throws -> Any? {
        let target = applicationIdentifier ?? ExtensionShims.application
        if target == ExtensionShims.application || target.hasPrefix("dino") {
            return try await ExtensionShims.answer(message, from: extensionContext, manager: self)
        }
        return nil
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        connectUsing port: WKWebExtension.MessagePort,
        for extensionContext: WKWebExtensionContext
    ) async throws {
        let app = port.applicationIdentifier ?? ""
        if app == ExtensionShims.application || app.hasPrefix("dino") {
            return
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        let extName = extensionContext.webExtension.displayName ?? extensionContext.uniqueIdentifier
        let id = extensionContext.uniqueIdentifier
        let alreadyApproved = Self.approvedPermissionSet(for: id)
        let missing = permissions.filter { !alreadyApproved.contains($0.rawValue) }
        if missing.isEmpty {
            return (permissions, nil)
        }

        let friendly = Self.humanReadablePermissions(missing.map(\.rawValue).sorted())
        if friendly.isEmpty {
            Self.addApprovedPermissions(missing.map(\.rawValue), for: id)
            return (permissions, nil)
        }

        let alert = NSAlert()
        alert.messageText = "Allow \"\(extName)\" additional capabilities?"
        alert.informativeText = friendly.joined(separator: "\n")
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Deny")
        alert.alertStyle = .informational
        if alert.runModal() == .alertFirstButtonReturn {
            Self.addApprovedPermissions(missing.map(\.rawValue), for: id)
            return (permissions, nil)
        }
        return (permissions.filter { alreadyApproved.contains($0.rawValue) }, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        let extName = extensionContext.webExtension.displayName ?? extensionContext.uniqueIdentifier
        let id = extensionContext.uniqueIdentifier
        let alreadyApproved = Self.approvedPatternSet(for: id)
        let missing = matchPatterns.filter { !alreadyApproved.contains($0.string) }
        if missing.isEmpty {
            return (matchPatterns, nil)
        }

        let patternList = missing.map(\.string).sorted().prefix(5).joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "Allow \"\(extName)\" to access websites?"
        alert.informativeText = "This extension is requesting permission to read and change data on websites including:\n\(patternList)\(missing.count > 5 ? "\n...and \(missing.count - 5) more" : "")\n\nDo you want to grant access?"
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Deny")
        alert.alertStyle = .informational
        if alert.runModal() == .alertFirstButtonReturn {
            Self.addApprovedPatterns(missing.map(\.string), for: id)
            return (matchPatterns, nil)
        }
        return (matchPatterns.filter { alreadyApproved.contains($0.string) }, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        actionsChanged += 1
    }
}

