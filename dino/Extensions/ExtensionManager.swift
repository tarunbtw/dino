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

    /// Active browser store reference.
    weak var store: BrowserStore?

    private var adapters: [UUID: ExtensionTab] = [:]
    private weak var previousActiveTab: ExtensionTab?
    private var hasNotifiedOpenWindow = false
    var anchors: [String: WeakView] = [:]
    lazy var currentWindow: ExtensionWindow = ExtensionWindow(manager: self)

    /// Finds the NSView anchor for an extension's button, falling back to the puzzle menu anchor.
    func anchor(for id: String) -> NSView? {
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
        if !hasNotifiedOpenWindow {
            hasNotifiedOpenWindow = true
            controller.didOpenWindow(currentWindow)
        }
        controller.didFocusWindow(currentWindow)
    }

    func didFocusWindow(for store: BrowserStore?, nsWindow: NSWindow? = nil) {
        if let store {
            self.store = store
        }
        didFocusWindow()
    }

    func didCloseWindow() {
        guard hasNotifiedOpenWindow else { return }
        hasNotifiedOpenWindow = false
        controller.didCloseWindow(currentWindow)
    }

    func didCloseWindow(windowId: UUID) {
        if let next = AppWindowCoordinator.shared.activeStore {
            self.store = next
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
        "vpnProvider", "printing", "ttsEngine"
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

    /// Loads an individual extension into WebKit from a clean prepared copy, restoring only explicitly granted permissions.
    func load(_ item: InstalledExtension) async -> Bool {
        let rawFolder = ExtensionManager.extensionsFolder.appendingPathComponent(item.id, isDirectory: true)
        guard FileManager.default.fileExists(atPath: rawFolder.path) else { return false }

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
            NSLog("[Dino Extensions] Failed preparing %@: %@", item.id, error.localizedDescription)
            return false
        }

        do {
            let extensionObj = try await WKWebExtension(resourceBaseURL: preparedFolder)
            let context = WKWebExtensionContext(for: extensionObj)
            context.uniqueIdentifier = item.id
            context.isInspectable = true

            if let stable = URL(string: "\(ExtensionManager.scheme)://\(item.id)/") {
                context.baseURL = stable
            }

            // Apply only explicitly approved permissions and host patterns (prompting via delegate when needed).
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
            return true
        } catch {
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

        _ = await load(installedExt)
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

        _ = await load(installedExt)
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

    static func approvedPermissionSet(for id: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: permKey(id)) ?? [])
    }

    static func approvedPatternSet(for id: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: patternKey(id)) ?? [])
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

    /// Activates an extension: opens its popup or fires its action.
    func activate(_ id: String) {
        guard let context = contexts[id] else { return }
        if ExtensionPopup.shared.closes(id) { return }

        let activeAdapter = store?.activeTab.flatMap { adapter(for: $0) }

        if let url = ExtensionManager.popupURL(for: context) {
            ExtensionPopup.shared.show(url, for: context, from: anchor(for: id))
            return
        }

        context.performAction(for: activeAdapter)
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
        [currentWindow]
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        currentWindow
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        guard let store else { return nil }
        var url = configuration.url ?? URL(string: "about:blank")!
        if url.scheme == nil || url.scheme?.isEmpty == true {
            if let resolved = URL(string: url.relativeString, relativeTo: extensionContext.baseURL)?.absoluteURL {
                url = resolved
            }
        } else if url.scheme == ExtensionManager.scheme && (url.path.isEmpty || url.path == "/") {
            if let fallback = ExtensionManager.defaultPageURL(for: extensionContext) {
                url = fallback
            }
        }
        let newTab = store.newTab(url: url, configuration: extensionContext.webViewConfiguration, select: configuration.shouldBeActive)
        return adapter(for: newTab)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionWindow)? {
        guard let store else { return nil }
        let urls = configuration.tabURLs
        let targetURLs = urls.isEmpty ? [URL(string: "about:blank")!] : urls
        for (idx, mutURL) in targetURLs.enumerated() {
            var url = mutURL
            if url.scheme == nil || url.scheme?.isEmpty == true {
                if let resolved = URL(string: url.relativeString, relativeTo: extensionContext.baseURL)?.absoluteURL {
                    url = resolved
                }
            } else if url.scheme == ExtensionManager.scheme && (url.path.isEmpty || url.path == "/") {
                if let fallback = ExtensionManager.defaultPageURL(for: extensionContext) {
                    url = fallback
                }
            }
            store.newTab(url: url, configuration: extensionContext.webViewConfiguration, select: idx == 0)
        }
        return currentWindow
    }

    func webExtensionController(
        _ controller: WKWebExtensionController,
        presentActionPopup action: WKWebExtension.Action,
        for extensionContext: WKWebExtensionContext,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let url = action.popupWebView?.url ?? ExtensionManager.popupURL(for: extensionContext)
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

        let permList = missing.map(\.rawValue).sorted().joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = "Allow \"\(extName)\" to access permissions?"
        alert.informativeText = "This extension is requesting access to:\n\(permList)\n\nDo you want to grant these permissions?"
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

