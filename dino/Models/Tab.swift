//
//  Tab.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI
import WebKit
import Combine

/// Lightweight console message entry captured from the page.
struct ConsoleEntry: Identifiable, Sendable {
    let id: UUID
    let level: Level
    let message: String
    let timestamp: Date

    enum Level: String, Codable, Sendable {
        case log
        case info
        case warn
        case error
    }

    init(id: UUID = UUID(), level: Level, message: String, timestamp: Date = Date()) {
        self.id = id
        self.level = level
        self.message = message
        self.timestamp = timestamp
    }
}

/// Metadata describing an inspected live DOM node in the page.
struct InspectedElementInfo: Sendable {
    let selector: String
    let tag: String
    let idAttr: String
    let classes: String
    let text: String
    let width: Int
    let height: Int
    let agentId: String?
}

/// Network request telemetry captured from client fetch / XHR.
struct NetworkEntry: Identifiable, Sendable {
    let id: UUID
    let method: String
    let url: String
    let status: Int
    let durationMs: Int
    let timestamp: Date
    let type: String
    let error: String?
    let responseBody: String?

    var isError: Bool { status >= 400 || status == 0 }

    init(id: UUID = UUID(), method: String, url: String, status: Int, durationMs: Int, timestamp: Date = Date(), type: String = "fetch", error: String? = nil, responseBody: String? = nil) {
        self.id = id
        self.method = method
        self.url = url
        self.status = status
        self.durationMs = durationMs
        self.timestamp = timestamp
        self.type = type
        self.error = error
        self.responseBody = responseBody
    }
}

/// Serializes automation actions per tab in strict FIFO arrival order to prevent focus collisions.
actor TabActionQueue {
    private var isExecuting = false
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []
    private var cancelledWaiters: Set<UUID> = []

    @discardableResult
    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if !isExecuting {
            isExecuting = true
            return true
        }
        let waitId = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueueWaiter(id: waitId, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waitId) }
        }
    }

    private func enqueueWaiter(id: UUID, continuation: CheckedContinuation<Bool, Never>) {
        if cancelledWaiters.remove(id) != nil {
            continuation.resume(returning: false)
            return
        }
        waiters.append((id: id, continuation: continuation))
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume(returning: false)
        } else {
            cancelledWaiters.insert(id)
        }
    }

    func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
        } else {
            isExecuting = false
        }
    }

    func cancelAll() {
        let pending = waiters
        waiters.removeAll()
        cancelledWaiters.removeAll()
        for waiter in pending {
            waiter.continuation.resume(returning: false)
        }
    }
}

/// Lifecycle execution tier for tabs under the memory governor.
enum TabTier: String, Codable, Sendable {
    case hot   // Active or recently focused tab: full GPU compositing, unrestricted timers
    case warm  // Inactive background tab: retained in memory, background timers active
    case cold  // Virtualized/suspended tab: webView unloaded, state preserved on disk/memory
}

@MainActor
private final class TabContentMessageRouter: NSObject, WKScriptMessageHandler {
    static let shared = TabContentMessageRouter()
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        (message.webView as? BrowserWebView)?.tab?.userContentController(userContentController, didReceive: message)
    }
}

/// Represents an individual browser tab.
/// Owns its WKWebView instance so switching tabs is instant and preserves scroll state.
@MainActor
final class Tab: NSObject, Identifiable, ObservableObject {
    let id: UUID
    
    @Published var url: URL?
    @Published var title: String
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0.0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isBlank: Bool = true
    @Published var favicon: NSImage? = nil
    @Published var isIncognito: Bool = false
    @Published var tier: TabTier = .hot
    var lastActiveTime: Date = Date()
    let actionQueue = TabActionQueue()
    var recentCrashTimestamps: [Date] = []

    // MARK: - Navigation History Stacks (Internal dino:// transitions only)
    var historyBackStack: [URL?] = []
    var historyForwardStack: [URL?] = []

    func updateNavigationState() {
        let nativeBack = webViewIfLoaded?.canGoBack ?? historyCanGoBackCache
        let nativeForward = webViewIfLoaded?.canGoForward ?? historyCanGoForwardCache
        let backAvailable = isInternalPage
            ? !historyBackStack.isEmpty
            : (nativeBack || !historyBackStack.isEmpty)
        let forwardAvailable = isInternalPage
            ? !historyForwardStack.isEmpty
            : (nativeForward || !historyForwardStack.isEmpty)
        if self.canGoBack != backAvailable {
            self.canGoBack = backAvailable
        }
        if self.canGoForward != forwardAvailable {
            self.canGoForward = forwardAvailable
        }
    }

    // MARK: - Developer Drawer & Live Inspection State
    @Published var isDevDrawerVisible: Bool = false
    @Published var isInspectorActive: Bool = false
    @Published var isZapperActive: Bool = false
    @Published var isReaderModeActive: Bool = false
    @Published var isShowingOfflinePage: Bool = false
    @Published var isAgentDriving: Bool = false
    @Published var wantsNextNewTabInSplit: Bool = false
    // MARK: - Phase 1: Tab Lifecycle, Grouping & Basecamp
    public enum TabPlace: String, Codable, Sendable {
        case basecamp, open, drifted
    }

    @Published var place: TabPlace = .open
    @Published var homeURL: URL? = nil
    @Published var groupId: UUID? = nil
    @Published var driftedAt: Date? = nil

    var isAwayFromHome: Bool {
        guard place == .basecamp, let home = homeURL, let current = url else { return false }
        return home != current
    }

    func goHome() {
        guard let target = homeURL ?? url else { return }
        load(url: target)
    }

    @Published var wantsNextNewTabIncognito: Bool = false
    @Published var isPinned: Bool = false
    @Published var isGhost: Bool = false
    @Published var isHitlActive: Bool = false
    @Published var hitlChallengeType: String? = nil
    @Published var spaceId: UUID? = nil
    @Published var profileType: DinoProfileType = DinoProfileManager.defaultProfile
    @Published var hoveredLink: String? = nil
    @Published var readerArticle: ReaderArticle? = nil
    @Published var consoleEntries: [ConsoleEntry] = []
    @Published var networkEntries: [NetworkEntry] = []
    @Published var inspectedElementInfo: InspectedElementInfo? = nil

    /// Detects if this tab is on a Chrome Web Store extension detail page and extracts the 32-letter ID.
    var chromeWebStoreExtensionId: String? {
        guard let url = url,
              let host = url.host,
              host.contains("chromewebstore.google.com") || host.contains("chrome.google.com"),
              url.path.contains("/detail/") else {
            return nil
        }
        return CrxDownloader.extractID(from: url.absoluteString)
    }

    /// Clean display title for the extension detected on this tab.
    var chromeWebStoreExtensionName: String? {
        guard chromeWebStoreExtensionId != nil else { return nil }
        if !title.isEmpty && title != "Chrome Web Store" {
            let clean = title.replacingOccurrences(of: " - Chrome Web Store", with: "")
                             .replacingOccurrences(of: " - Chrome web store", with: "")
            if !clean.isEmpty { return clean }
        }
        if let pathComponents = url?.pathComponents, pathComponents.count >= 3 {
            let slug = pathComponents[pathComponents.count - 2]
            if slug != "detail" {
                return slug.replacingOccurrences(of: "-", with: " ").capitalized
            }
        }
        return "Extension"
    }

    // MARK: - Fluid Two-Finger Swipe Navigation State
    enum SwipeDirection {
        case back
        case forward
    }

    struct SwipeGestureState {
        var direction: SwipeDirection
        var progress: CGFloat
        var distance: CGFloat
        var isTriggered: Bool
    }

    enum PendingDialogType: String {
        case alert
        case confirm
        case prompt
    }

    struct PendingDialog {
        let type: PendingDialogType
        let message: String
        let defaultText: String?
        let timestamp: Date
        let resolve: (Any?) -> Void
    }

    @Published var swipeState: SwipeGestureState? = nil
    @Published var lastNavigationError: String? = nil
    @Published var lastDialog: String? = nil
    @Published var dialogPolicy: String = "dismiss"
    @Published var dialogPromptResponse: String = ""
    var pendingDialog: PendingDialog? = nil
    var dialogTimeoutTask: Task<Void, Never>? = nil
    var onDialogAppeared: ((PendingDialog) -> Void)? = nil
    @Published var navigationSeq: Int = 0
    @Published var committedNavigationSeq: Int = 0
    @Published var finishedNavigationSeq: Int = 0
    @Published var lastFailedNavigationSeq: Int = 0
    @Published var lastNavigationStartTime: Date? = nil
    @Published var lastNavigationFinishTime: Date? = nil
    var lastDocumentHTTPStatus: Int = 200
    var openerTabId: UUID? = nil
    
    // MARK: - Automation Driver
    private var _driver: TabAutomationDriver?
    var driver: TabAutomationDriver {
        if let d = _driver { return d }
        let d = TabAutomationDriver(tab: self)
        _driver = d
        return d
    }
    
    private let frameBridgeNonce = UUID().uuidString
    var allowNextFileNavigation: Bool = false
    var activeExtensionHost: String? = nil
    weak var offlineNavigation: WKNavigation? = nil
    var isPendingOfflineHTML: Bool = false
    weak var mockNavigation: WKNavigation? = nil
    var isPendingMockHTML: Bool = false
    var supersededByMockSeq: Int = 0
    var pendingMockStatus: Int = 200
    var pendingMockBody: String? = nil
    var onDidFinishNavigation: (() -> Void)? = nil
    private weak var mockPageScript: WKUserScript? = nil
    private weak var mockClientScript: WKUserScript? = nil
    private var blockedContentRuleList: WKContentRuleList? = nil
    private var savedInteractionState: Data? = nil
    private var historyCanGoBackCache: Bool = false
    private var historyCanGoForwardCache: Bool = false
    private var storedCustomConfig: WKWebViewConfiguration? = nil
    private var storedExactConfig: Bool = false
    var currentNavigation: WKNavigation? = nil
    var blockedURLPatterns: [String] = []
    var mockRoutes: [[String: Any]] = []

    func syncMockRoutes() {
        let js: String
        if !mockRoutes.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: mockRoutes),
           let json = String(data: data, encoding: .utf8) {
            js = "window.__dino_mock_routes = \(json);"
        } else {
            js = "window.__dino_mock_routes = [];"
        }
        guard let wv = webViewIfLoaded else { return }
        wv.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
        wv.evaluateJavaScript(js, in: nil, in: .defaultClient, completionHandler: nil)

        // Persist mock routes at .atDocumentStart on the tab's UCC so inline <script> fetch() runs see them immediately on navigation.
        let ucc = wv.configuration.userContentController
        let preserved = ucc.userScripts.filter { $0 !== mockPageScript && $0 !== mockClientScript }
        ucc.removeAllUserScripts()
        for script in preserved {
            ucc.addUserScript(script)
        }
        if !mockRoutes.isEmpty {
            let pageScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
            let clientScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)
            ucc.addUserScript(pageScript)
            ucc.addUserScript(clientScript)
            mockPageScript = pageScript
            mockClientScript = clientScript
        } else {
            mockPageScript = nil
            mockClientScript = nil
        }
    }

    private static func contentBlockerRegex(forGlob pattern: String) -> String {
        let escapedSet = Set<Character>([".", "+", "(", ")", "[", "]", "^", "$", "|", "{", "}", "\\"])
        var out = "^"
        for ch in pattern {
            if ch == "*" {
                out += ".*"
            } else if ch == "?" {
                out += "."
            } else if escapedSet.contains(ch) {
                out.append("\\")
                out.append(ch)
            } else {
                out.append(ch)
            }
        }
        out += "$"
        return out
    }

    /// Syncs `blockedURLPatterns` as a compiled `WKContentRuleList` so WebKit blocks subresources (`<script>`, `<img>`, `<link>`) at the network layer.
    func syncBlockedContentRules() async {
        guard let wv = webViewIfLoaded else { return }
        let ucc = wv.configuration.userContentController
        let ruleIdentifier = "dino-block-\(id.uuidString)"
        if let existing = blockedContentRuleList {
            ucc.remove(existing)
            blockedContentRuleList = nil
        }
        guard !blockedURLPatterns.isEmpty else {
            try? await WKContentRuleListStore.default()?.removeContentRuleList(forIdentifier: ruleIdentifier)
            return
        }
        let rules: [[String: Any]] = blockedURLPatterns.map { pattern in
            [
                "trigger": ["url-filter": Self.contentBlockerRegex(forGlob: pattern)],
                "action": ["type": "block"]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let jsonStr = String(data: data, encoding: .utf8),
              let store = WKContentRuleListStore.default(),
              let compiled = try? await store.compileContentRuleList(forIdentifier: ruleIdentifier, encodedContentRuleList: jsonStr) else {
            return
        }
        if let curExisting = blockedContentRuleList {
            ucc.remove(curExisting)
        }
        ucc.add(compiled)
        blockedContentRuleList = compiled
    }
    private var navigationSeqMap: [ObjectIdentifier: Int] = [:]

    func recordNavigation(_ navigation: WKNavigation?, for seq: Int) {
        guard let navigation = navigation else { return }
        navigationSeqMap[ObjectIdentifier(navigation)] = seq
    }

    func sequence(for navigation: WKNavigation?) -> Int? {
        guard let navigation = navigation else { return nil }
        return navigationSeqMap[ObjectIdentifier(navigation)]
    }

    /// Staged file URLs ready for programmatic consumption by runOpenPanelWith during agent file uploads.
    var stagedUploadURLs: [URL]? = nil
    var stagedUploadTimeoutTimer: Timer? = nil

    func stageUpload(urls: [URL]) {
        stagedUploadURLs = urls
        stagedUploadTimeoutTimer?.invalidate()
        stagedUploadTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stagedUploadURLs = nil
            }
        }
    }

    func clearStagedUpload() {
        stagedUploadTimeoutTimer?.invalidate()
        stagedUploadTimeoutTimer = nil
        stagedUploadURLs = nil
    }
    
    /// The retained custom web view for this tab.
    private var _webView: BrowserWebView?

    var webViewIfLoaded: BrowserWebView? { _webView }

    var webView: BrowserWebView {
        if let wv = _webView { return wv }
        return buildAndBindWebView(restoreInteractionState: true)
    }

    func replaceWebView(_ newWebView: BrowserWebView, userContentController: WKUserContentController) {
        self._webView = newWebView
        bindWebView(newWebView, userContentController: userContentController)
    }

    @discardableResult
    private func buildAndBindWebView(restoreInteractionState: Bool) -> BrowserWebView {
        let extensionConfig = ExtensionManager.shared.configuration(for: self.url)
        let baseConfig = storedCustomConfig ?? extensionConfig ?? WebKitPool.makeConfiguration(profile: self.profileType, isIncognito: self.isIncognito)
        let effectiveConfig = storedExactConfig ? baseConfig : ((baseConfig.copy() as? WKWebViewConfiguration) ?? baseConfig)
        if let currentURL = self.url,
           (currentURL.scheme == ExtensionManager.scheme || currentURL.scheme == "webkit-extension"),
           let host = currentURL.host,
           ExtensionManager.shared.contexts[host]?.webViewConfiguration != nil {
            self.activeExtensionHost = host
        }
        let ucc = effectiveConfig.userContentController
        let wv = Self.makeConfiguredWebView(configuration: effectiveConfig)
        self._webView = wv
        bindWebView(wv, userContentController: ucc)
        if restoreInteractionState, let state = savedInteractionState {
            wv.interactionState = state
            savedInteractionState = nil
            lastActiveTime = Date()
        }
        return wv
    }

    func cleanupWebView(_ wv: BrowserWebView) {
        observers.forEach { $0.invalidate() }
        observers.removeAll()
        if let blockedRule = blockedContentRuleList {
            wv.configuration.userContentController.remove(blockedRule)
            blockedContentRuleList = nil
        }
        detachContentHandlers(from: wv.configuration.userContentController)
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.tab = nil
        wv.stopLoading()
        wv.loadHTMLString("", baseURL: nil)
        wv.removeFromSuperview()
    }
    
    /// Optional hook called when web content requests opening a new window (e.g. target="_blank").
    var onOpenURLInNewTab: ((URL) -> Void)?

    /// Hook to create a full new tab and return its WKWebView when a page requests window.open / target="_blank"
    var onOpenTabWithWebView: ((WKWebViewConfiguration, WKNavigationAction) -> WKWebView?)?

    /// Hook to close this tab if it was opened solely for an immediate file download
    var onRequestCloseTab: (() -> Void)?

    /// Hook to request opening a new tab
    var onRequestNewTab: ((URL?) -> Void)?

    /// Hook to request peeking at a link in a floating preview
    var onRequestPeek: ((URL) -> Void)?

    /// Hook to request duplicating this tab
    var onRequestDuplicateTab: (() -> Void)?

    /// Hook called when this tab receives user interaction / focus
    var onDidFocus: (() -> Void)?
    
    private(set) var hasLoaded: Bool = false
    var observers: [NSKeyValueObservation] = []

    init(id: UUID = UUID(), initialURL: URL? = nil, configuration: WKWebViewConfiguration? = nil, exactConfiguration: Bool = false, profileType: DinoProfileType? = nil, isIncognito: Bool = false, isGhost: Bool = false, lazy: Bool = false) {
        self.id = id
        self.url = initialURL
        self.isIncognito = isIncognito
        self.isGhost = isGhost
        let effectiveProfile = profileType ?? DinoProfileManager.defaultProfile
        self.profileType = effectiveProfile

        if let initialURL = initialURL,
           (initialURL.scheme == ExtensionManager.scheme || initialURL.scheme == "webkit-extension"),
           let host = initialURL.host,
           let ext = ExtensionManager.shared.installed.first(where: { $0.id == host }) {
            self.title = ext.name
        } else if isIncognito && (initialURL == nil || initialURL?.absoluteString == "about:blank") {
            self.title = "Private Tab"
        } else {
            self.title = initialURL?.host ?? "New Tab"
        }

        self.isBlank = (initialURL == nil || initialURL?.absoluteString == "about:blank")
        
        self.storedCustomConfig = configuration
        self.storedExactConfig = exactConfiguration
        if lazy && initialURL != nil && configuration == nil {
            self._webView = nil
            super.init()
            self.hasLoaded = false
            self.tier = .cold
        } else {
            let extensionConfig = ExtensionManager.shared.configuration(for: initialURL)
            let baseConfig = configuration ?? extensionConfig ?? WebKitPool.makeConfiguration(profile: effectiveProfile, isIncognito: isIncognito)
            // Preserve WebKit's exact configuration when invoked from createWebViewWith; copy pooled/shared configs per tab.
            let effectiveConfig = exactConfiguration ? baseConfig : ((baseConfig.copy() as? WKWebViewConfiguration) ?? baseConfig)
            if let initialURL = initialURL,
               (initialURL.scheme == ExtensionManager.scheme || initialURL.scheme == "webkit-extension"),
               let host = initialURL.host,
               ExtensionManager.shared.contexts[host]?.webViewConfiguration != nil {
                self.activeExtensionHost = host
            }
            let ucc = effectiveConfig.userContentController

            let webView = Self.makeConfiguredWebView(configuration: effectiveConfig)
            self._webView = webView

            super.init()

            bindWebView(webView, userContentController: ucc)
        }
        
        if let initialURL = initialURL {
            if lazy {
                self.hasLoaded = false
            } else {
                self.hasLoaded = true
                load(url: initialURL)
            }
        } else {
            self.hasLoaded = true
        }
    }

    static func makeConfiguredWebView(configuration: WKWebViewConfiguration) -> BrowserWebView {
        let webView = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 1180, height: 730), configuration: configuration)
        webView.appearance = SettingsStore.shared.currentAppearance
        webView.customUserAgent = WebKitPool.customUserAgent
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.setMagnification(1.0, centeredAt: .zero)
        webView.pageZoom = 1.0
        webView.isInspectable = true
        return webView
    }

    func bindWebView(_ webView: BrowserWebView, userContentController: WKUserContentController) {
        webView.tab = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        attachContentHandlers(to: userContentController)
        setupObservers()
        if DinoHeadlessManager.isHeadless {
            DinoHeadlessManager.shared.attachTabWebView(webView)
        }
        if !mockRoutes.isEmpty || !blockedURLPatterns.isEmpty {
            syncMockRoutes()
            if !blockedURLPatterns.isEmpty {
                Task { @MainActor [weak self] in
                    await self?.syncBlockedContentRules()
                }
            }
        }
    }

    /// Loads the URL if this tab was lazily preserved in the background on startup.
    func ensureLoaded() {
        guard !hasLoaded, let url = self.url, !isBlank, !isInternalPage else { return }
        hasLoaded = true
        load(url: url)
    }

    // MARK: - Tab Tier Virtualization (Hot / Warm / Cold)

    /// Marks an idle background tab as cold, preserving its WKWebView interaction state and
    /// tearing down the underlying WKWebView so WebContent OS processes and RAM are reclaimed.
    func dehydrateToCold(force: Bool = false) {
        guard tier != .cold, self.url != nil, !isBlank, !isInternalPage else { return }
        if !force && (isLoading || isPlayingAudio) { return }
        tier = .cold
        guard let wv = _webView else { return }
        if force && wv.isLoading {
            wv.stopLoading()
            isLoading = false
        }
        if let liveURL = wv.url {
            self.url = liveURL
        }
        if let liveTitle = wv.title?.trimmingCharacters(in: .whitespacesAndNewlines), !liveTitle.isEmpty {
            self.title = liveTitle
        }
        self.historyCanGoBackCache = wv.canGoBack
        self.historyCanGoForwardCache = wv.canGoForward
        self.savedInteractionState = wv.interactionState as? Data
        // Drop cached response bodies & WebKit memory cache when dehydrating idle tabs to curb RAM growth.
        networkEntries = networkEntries.map {
            $0.responseBody == nil ? $0 : NetworkEntry(id: $0.id, method: $0.method, url: $0.url, status: $0.status, durationMs: $0.durationMs, timestamp: $0.timestamp, type: $0.type, error: $0.error, responseBody: nil)
        }
        let ds = wv.configuration.websiteDataStore
        cleanupWebView(wv)
        self._webView = nil
        updateNavigationState()
        Task { @MainActor in
            await ds.removeData(ofTypes: [WKWebsiteDataTypeMemoryCache], modifiedSince: .distantPast)
        }
    }

    /// Rehydrates a cold tab back into the active foreground tier.
    func hydrateToHot() {
        lastActiveTime = Date()
        tier = .hot
        guard !isBlank, !isInternalPage else { return }
        let hadSavedState = (savedInteractionState != nil)
        let wv = self.webView
        // If webView never completed initial load (e.g. restored from lazy session) or state had no item, load now.
        if (!hadSavedState && wv.url == nil) || (wv.url == nil && wv.backForwardList.currentItem == nil), let u = self.url {
            load(url: u)
        }
    }

    // MARK: - Swipe Gesture Coordinator
    func updateSwipeGesture(direction: SwipeDirection, progress: CGFloat, distance: CGFloat, isTriggered: Bool) {
        self.swipeState = SwipeGestureState(
            direction: direction,
            progress: progress,
            distance: distance,
            isTriggered: isTriggered
        )
    }

    func cancelSwipeGesture() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
            self.swipeState = nil
        }
    }

    func finishSwipeGesture(commit: Bool, direction: SwipeDirection) {
        if commit {
            withAnimation(.easeOut(duration: 0.2)) {
                self.swipeState = nil
            }
            if direction == .back {
                self.goBack()
            } else {
                self.goForward()
            }
        } else {
            cancelSwipeGesture()
        }
    }

    private static let contentHandlerSpecs: [(name: String, world: WKContentWorld)] = [
        ("dinoConsole", .page),
        ("dinoConsole", .defaultClient),
        ("dinoNetwork", .page),
        ("dinoNetwork", .defaultClient),
        ("dinoInspect", .defaultClient),
        ("dinoZapper", .defaultClient),
        ("dinoFrameBridge", .defaultClient),
        ("dinoLinkHover", .defaultClient),
        ("dinoAutofill", .defaultClient),
        ("dinoMedia", .defaultClient),
    ]
    private static let uccAttachments = NSMapTable<WKUserContentController, NSHashTable<Tab>>.weakToStrongObjects()

    func attachContentHandlers(to ucc: WKUserContentController) {
        if let existing = Self.uccAttachments.object(forKey: ucc) {
            existing.add(self)
            return
        }

        let table = NSHashTable<Tab>.weakObjects()
        table.add(self)
        Self.uccAttachments.setObject(table, forKey: ucc)

        ContentBlockerService.shared.attach(to: ucc)

        let nonceScript = WKUserScript(
            source: "window.__dino_bridge_nonce = \"\(frameBridgeNonce)\";",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .defaultClient
        )
        ucc.addUserScript(nonceScript)

        for spec in Self.contentHandlerSpecs {
            ucc.add(TabContentMessageRouter.shared, contentWorld: spec.world, name: spec.name)
        }

        let linkScript = WKUserScript(
            source: TabScripts.linkHoverAndAutofillScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false,
            in: .defaultClient
        )
        ucc.addUserScript(linkScript)

        let mediaScript = WKUserScript(
            source: TabScripts.mediaPlaybackScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .defaultClient
        )
        ucc.addUserScript(mediaScript)
    }

    func detachContentHandlers(from ucc: WKUserContentController) {
        guard let table = Self.uccAttachments.object(forKey: ucc) else { return }
        table.remove(self)
        guard table.allObjects.isEmpty else { return }

        Self.uccAttachments.removeObject(forKey: ucc)
        ContentBlockerService.shared.detach(from: ucc)
        for spec in Self.contentHandlerSpecs {
            ucc.removeScriptMessageHandler(forName: spec.name, contentWorld: spec.world)
        }
    }

    /// Tear down observers and script handlers when tab is explicitly closed
    func cleanup() {
        observers.forEach { $0.invalidate() }
        observers.removeAll()
        dialogTimeoutTask?.cancel()
        dialogTimeoutTask = nil
        if let pending = pendingDialog {
            pendingDialog = nil
            pending.resolve(nil)
        }
        onDialogAppeared = nil
        clearStagedUpload()
        if let wv = _webView {
            cleanupWebView(wv)
            _webView = nil
        }
        savedInteractionState = nil
        onDidFinishNavigation = nil
        Task { [actionQueue] in
            await actionQueue.cancelAll()
        }
    }

    deinit {
        observers.forEach { $0.invalidate() }
        observers.removeAll()
        dialogTimeoutTask?.cancel()
        stagedUploadTimeoutTimer?.invalidate()
    }

    // MARK: - Find in Page (⌘F)
    @Published var isFindBarVisible: Bool = false
    @Published var findQuery: String = ""
    @Published var findHasMatches: Bool = false
    @Published var findCount: Int? = nil

    // MARK: - Media & Sound Playback
    @Published var isPlayingAudio: Bool = false {
        didSet {
            if oldValue != isPlayingAudio {
                onMediaPlaybackStateChanged?()
            }
        }
    }
    @Published var isAudioPausedByPlayer: Bool = false {
        didSet {
            if oldValue != isAudioPausedByPlayer {
                onMediaPlaybackStateChanged?()
            }
        }
    }
    var onMediaPlaybackStateChanged: (() -> Void)?

}
