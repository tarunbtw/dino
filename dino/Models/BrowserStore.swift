//
//  BrowserStore.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI
import Combine
import WebKit

/// Named contextual workspace grouping tabs with an icon and accent color.
struct Space: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var icon: String // SF Symbol: e.g. "person.fill", "briefcase.fill", "sparkles", "globe"
    var colorHex: String
    var sharesWithId: UUID? = nil

    static let defaultFirstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID()
    static let defaultSecondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002") ?? UUID()

    static let defaultSpaces: [Space] = [
        Space(id: defaultFirstID, name: "Personal", icon: "person.fill", colorHex: "#8AB4F8"),
        Space(id: defaultSecondID, name: "Work", icon: "briefcase.fill", colorHex: "#81C995")
    ]
}

/// Root state container for Dino browser window.
/// Manages open tabs, the currently focused tab, and browser actions.
@MainActor
final class BrowserStore: ObservableObject {
    @Published var tabs: [Tab] = []
    @Published var activeTabId: UUID?
    @Published var isAddressBarFocused: Bool = false
    @Published var isEditingCurrentURL: Bool = false
    @Published var splitPairs: [SplitPair] = []
    @Published var spaces: [Space] = Space.defaultSpaces
    @Published var activeSpaceId: UUID = Space.defaultFirstID
    @Published var isShowingNewSpaceSheet: Bool = false
    @Published var isShowingArcImportModal: Bool = false
    @Published var isShowingExtensionsModal: Bool = false
    @Published var peekTab: Tab? = nil
    @Published var peekFromTabId: UUID? = nil
    @Published var isAutopilotRailVisible: Bool = false
    @Published var isAutopilotMinimized: Bool = false
    @Published var draggingTabId: UUID? = nil
    @Published var hoveredDropGroupId: UUID? = nil

    // MARK: - Split Picker State
    @Published var splitPickAnchor: Tab? = nil
    @Published var splitPickSide: SplitSide = .left
    var isPickingSplit: Bool { splitPickAnchor != nil }

    // MARK: - Window Fullscreen & Menu Bar Glide
    @Published var menuBarDrop: CGFloat = 0

    // MARK: - Quick Switcher (⌃Tab) State
    @Published var isQuickSwitcherVisible: Bool = false
    @Published var quickSwitcherPickedId: UUID? = nil
    @Published var tabSnapshots: [UUID: NSImage] = [:]

    struct ClosedTabSnapshot {
        let url: URL?
        let title: String
        let isIncognito: Bool
    }

    @Published var recentlyClosedTabs: [ClosedTabSnapshot] = []

    var activeTab: Tab? {
        tabs.first { $0.id == activeTabId }
    }

    var activeSplitPair: SplitPair? {
        guard let currentId = activeTabId else { return nil }
        return splitPairs.first { $0.contains(currentId) }
    }

    var activeSpace: Space {
        spaces.first { $0.id == activeSpaceId } ?? spaces[0]
    }

    /// Tab playing audio out of sight (for the Mini Player capsule).
    /// Prioritizes background tabs in the active space context (or pinned / unassigned), then any background tab across spaces.
    var miniPlayerTab: Tab? {
        if let currentSpaceTab = tabs.first(where: {
            ($0.spaceId == activeSpaceId || $0.spaceId == nil || $0.isPinned) &&
            ($0.isPlayingAudio || $0.isAudioPausedByPlayer) &&
            $0.id != activeTabId &&
            !$0.isBlank &&
            !$0.isGhost
        }) {
            return currentSpaceTab
        }

        return tabs.first {
            ($0.isPlayingAudio || $0.isAudioPausedByPlayer) &&
            $0.id != activeTabId &&
            !$0.isBlank &&
            !$0.isGhost
        }
    }

    /// Tabs visible in the current view context: all pinned tabs + unpinned tabs belonging to the active space (excluding background ghost tabs).
    var visibleTabs: [Tab] {
        tabs.filter { tab in
            !tab.isGhost && (tab.isPinned || tab.spaceId == activeSpaceId || tab.spaceId == nil)
        }
    }

    // MARK: - Phase 1: Tab Lifecycle, Grouping & Basecamp
    @Published var tabGroups: [TabGroup] = []
    @Published var renamingGroupId: UUID? = nil
    @Published var unseenTidiedSpaces: Set<UUID> = []

    var basecampTabs: [Tab] {
        tabs.filter { ($0.place == .basecamp || $0.isPinned) && !$0.isGhost && ($0.spaceId == activeSpaceId || $0.spaceId == nil) }
    }

    var openTabs: [Tab] {
        tabs.filter { $0.place == .open && !$0.isPinned && !$0.isGhost && ($0.spaceId == activeSpaceId || $0.spaceId == nil) }
    }

    var driftedTabs: [Tab] {
        tabs.filter { $0.place == .drifted && !$0.isGhost && ($0.spaceId == activeSpaceId || $0.spaceId == nil) }
    }

    var looseTabs: [Tab] {
        openTabs.filter { $0.groupId == nil }
    }

    var tabGroupsForActiveSpace: [TabGroup] {
        tabGroups.filter { $0.spaceId == activeSpaceId }
    }

    var hasUnseenTidied: Bool {
        unseenTidiedSpaces.contains(activeSpaceId) && !driftedTabs.isEmpty
    }

    func tabs(in group: TabGroup) -> [Tab] {
        tabs.filter { $0.groupId == group.id && $0.place == .open && !$0.isGhost }
    }

    func markTidiedSeen() {
        unseenTidiedSpaces.remove(activeSpaceId)
    }

    @discardableResult
    func createTabGroup(name: String = TabGroup.defaultName, spaceId: UUID? = nil, initialTabId: UUID? = nil) -> TabGroup {
        let sid = spaceId ?? activeSpaceId
        let newGroup = TabGroup(spaceId: sid, name: name)
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tabGroups.append(newGroup)
            if let initialTabId, let tab = tabs.first(where: { $0.id == initialTabId }) {
                tab.groupId = newGroup.id
            }
            renamingGroupId = newGroup.id
        }
        persistSession()
        return newGroup
    }

    /// Automatically dissolves empty tab groups.
    func pruneEmptyGroups() {
        let occupiedGroupIds = Set(tabs.compactMap(\.groupId))
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tabGroups.removeAll { !occupiedGroupIds.contains($0.id) }
        }
    }

    func toggleFoldGroup(id: UUID) {
        guard let idx = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tabGroups[idx].isFolded.toggle()
        }
        persistSession()
    }

    func renameGroup(id: UUID, name: String) {
        guard let idx = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        let clean = TabGroup.cleanName(name) ?? TabGroup.defaultName
        tabGroups[idx].name = clean
        if renamingGroupId == id {
            renamingGroupId = nil
        }
        persistSession()
    }

    func removeGroup(id: UUID) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            for tab in tabs where tab.groupId == id {
                tab.groupId = nil
            }
            tabGroups.removeAll { $0.id == id }
            if renamingGroupId == id {
                renamingGroupId = nil
            }
        }
        persistSession()
    }

    func moveTab(tabId: UUID, toGroupId: UUID?) {
        guard let tab = tabs.first(where: { $0.id == tabId }) else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tab.groupId = toGroupId
            if let toGroupId, let idx = tabGroups.firstIndex(where: { $0.id == toGroupId }) {
                tabGroups[idx].isFolded = false
            }
            pruneEmptyGroups()
        }
        persistSession()
    }

    func addToBasecamp(tab: Tab) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tab.place = .basecamp
            tab.isPinned = true
            tab.homeURL = tab.url
            tab.groupId = nil
        }
        persistSession()
    }

    func removeFromBasecamp(tab: Tab) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tab.place = .open
            tab.isPinned = false
        }
        persistSession()
    }

    func drift(tab: Tab) {
        guard tab.place == .open && !tab.isPinned && tab.groupId == nil else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tab.place = .drifted
            tab.driftedAt = Date()
            if let sid = tab.spaceId {
                unseenTidiedSpaces.insert(sid)
            }
            if activeTabId == tab.id {
                let remaining = openTabs.filter { $0.id != tab.id }
                activeTabId = remaining.first?.id
            }
        }
        persistSession()
    }

    func restoreDrifted(tab: Tab) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            tab.place = .open
            tab.driftedAt = nil
            tab.lastActiveTime = Date()
            activeTabId = tab.id
        }
        persistSession()
    }

    func restoreAllDrifted() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            for tab in driftedTabs {
                tab.place = .open
                tab.driftedAt = nil
                tab.lastActiveTime = Date()
            }
            unseenTidiedSpaces.remove(activeSpaceId)
        }
        persistSession()
    }

    var pinnedTabs: [Tab] {
        tabs.filter { ($0.place == .basecamp || $0.isPinned) && !$0.isGhost }
    }

    var ghostTabs: [Tab] {
        tabs.filter { $0.isGhost }
    }

    /// Suppresses per-tab disk writes during multi-tab startup restore or bulk import.
    let windowId: UUID
    let isPrivateWindow: Bool
    private let managedByCoordinator: Bool
    private let isHeadlessMode: Bool
    @Published var windowCornerRadius: CGFloat? = nil
    var isBatchUpdating: Bool = false

    func cleanup() {
        closePeek()
        for tab in tabs {
            tab.cleanup()
            ExtensionManager.shared.didCloseTab(id: tab.id)
        }
        tabs.removeAll()
        splitPairs.removeAll()
        tabGroups.removeAll()
        tabSnapshots.removeAll()
        recentlyClosedTabs.removeAll()
        activeTabId = nil
        ExtensionManager.shared.didCloseWindow(windowId: windowId)
    }

    init(
        headless: Bool? = nil,
        windowId: UUID = UUID(),
        restoredWindow: StoredWindowSession? = nil,
        isPrivate: Bool = false,
        sharedSpaces: [Space]? = nil,
        managedByCoordinator: Bool = false
    ) {
        self.windowId = windowId
        self.isPrivateWindow = isPrivate
        self.managedByCoordinator = managedByCoordinator
        self.isHeadlessMode = headless ?? DinoHeadlessManager.isHeadless
        let isHeadlessMode = self.isHeadlessMode

        if let sharedSpaces, !sharedSpaces.isEmpty {
            self.spaces = sharedSpaces
        }

        if let restoredWindow {
            isBatchUpdating = true
            if let restoredActiveSpace = restoredWindow.activeSpaceId,
               self.spaces.contains(where: { $0.id == restoredActiveSpace }) {
                self.activeSpaceId = restoredActiveSpace
            }
            self.tabGroups = restoredWindow.groups
            if !restoredWindow.tabs.isEmpty {
                var selectedActive = false
                for (idx, record) in restoredWindow.tabs.enumerated() {
                    let targetSpace = record.spaceId ?? activeSpaceId
                    let shouldSelect = (restoredWindow.activeTabIndex == idx) || (!selectedActive && restoredWindow.activeTabIndex == nil && targetSpace == activeSpaceId)
                    if shouldSelect { selectedActive = true }
                    let tab = newTab(
                        url: record.url,
                        select: shouldSelect,
                        lazy: !shouldSelect,
                        spaceId: targetSpace
                    )
                    tab.place = record.place
                    tab.isPinned = (record.place == .basecamp)
                    tab.groupId = record.groupId
                    tab.homeURL = record.homeURL
                }
                if !selectedActive, let first = tabs.first {
                    selectTab(id: first.id)
                }
            }
            pruneEmptyGroups()
            isBatchUpdating = false
        } else if !managedByCoordinator && !isHeadlessMode, let session = SessionManager.shared.restoreSession() {
            isBatchUpdating = true
            if let restoredSpaces = session.spaces, !restoredSpaces.isEmpty {
                self.spaces = restoredSpaces
            }
            if let restoredActiveSpace = session.activeSpaceId,
               self.spaces.contains(where: { $0.id == restoredActiveSpace }) {
                self.activeSpaceId = restoredActiveSpace
            }
            self.tabGroups = session.groups
            if !session.tabs.isEmpty {
                var selectedActive = false
                for record in session.tabs {
                    let targetSpace = record.spaceId ?? activeSpaceId
                    let shouldSelect = !selectedActive && targetSpace == activeSpaceId
                    if shouldSelect { selectedActive = true }
                    let tab = newTab(
                        url: record.url,
                        select: shouldSelect,
                        lazy: !shouldSelect,
                        spaceId: targetSpace
                    )
                    tab.place = record.place
                    tab.isPinned = (record.place == .basecamp)
                    tab.groupId = record.groupId
                    tab.homeURL = record.homeURL
                }
                if !selectedActive, let first = tabs.first {
                    selectTab(id: first.id)
                }
            } else {
                let restoredURLs = SessionManager.shared.restore()
                for (idx, url) in restoredURLs.enumerated() {
                    _ = newTab(url: url, select: idx == 0, lazy: idx != 0)
                }
            }
            pruneEmptyGroups()
            isBatchUpdating = false
        } else if !managedByCoordinator && !isHeadlessMode {
            isBatchUpdating = true
            let restoredURLs = SessionManager.shared.restore()
            if !restoredURLs.isEmpty {
                for (idx, url) in restoredURLs.enumerated() {
                    _ = newTab(url: url, select: idx == 0, lazy: idx != 0)
                }
            }
            pruneEmptyGroups()
            isBatchUpdating = false
        }
        if isPrivateWindow && tabs.isEmpty {
            _ = newTab(url: nil, isIncognito: true, select: true)
        }
        if !isHeadlessMode,
           !DinoApp.isUITesting,
           SettingsStore.shared.hasCompletedOnboarding,
           activeTab == nil || activeTab?.isBlank == true {
            isAddressBarFocused = true
        }
        if !self.isHeadlessMode {
            ExtensionManager.shared.start(with: self)
        }
    }

    /// Persists open session tabs, spaces, and groups to disk (excluding background ghost tabs and incognito tabs).
    func persistSession() {
        guard !isBatchUpdating,
              !DinoApp.isUITesting,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if managedByCoordinator {
            AppWindowCoordinator.shared.persistAllWindows()
            return
        }
        let persistentTabs = tabs.filter { !$0.isGhost && !$0.isIncognito }
        SessionManager.shared.save(
            tabs: persistentTabs,
            groups: tabGroups,
            spaces: spaces,
            activeSpaceId: activeSpaceId,
            activeTabId: activeTabId
        )
    }

    /// Wires callbacks, registers extension lifecycle, and optionally appends/selects a tab.
    func attachTab(_ tab: Tab, select: Bool = true, append: Bool = true) {
        wireTabCallbacks(tab)

        tab.onOpenURLInNewTab = { [weak self, weak tab] targetURL in
            guard let self else { return }
            let isIncog = (tab?.wantsNextNewTabIncognito == true) || (tab?.isIncognito ?? false)
            tab?.wantsNextNewTabIncognito = false
            let newCreated = self.newTab(url: targetURL, isIncognito: isIncog, select: true)
            newCreated.openerTabId = tab?.id
            DinoCDPSessionManager.shared.notifyTargetCreated(tab: newCreated, serverPort: DinoAgentServer.shared.port)
            if tab?.wantsNextNewTabInSplit == true {
                tab?.wantsNextNewTabInSplit = false
                if let tab = tab {
                    self.splitTab(primaryId: tab.id, secondaryId: newCreated.id)
                }
            }
        }

        tab.onOpenTabWithWebView = { [weak self, weak tab] config, action in
            guard let self else { return nil }
            let targetURL = action.request.url
            let isIncog = (tab?.wantsNextNewTabIncognito == true) || (tab?.isIncognito ?? false)
            tab?.wantsNextNewTabIncognito = false
            let newCreated = self.newTab(url: targetURL, configuration: config, exactConfiguration: true, isIncognito: isIncog, select: true)
            newCreated.openerTabId = tab?.id
            DinoCDPSessionManager.shared.notifyTargetCreated(tab: newCreated, serverPort: DinoAgentServer.shared.port)
            if tab?.wantsNextNewTabInSplit == true {
                tab?.wantsNextNewTabInSplit = false
                if let tab = tab {
                    self.splitTab(primaryId: tab.id, secondaryId: newCreated.id)
                }
            }
            return newCreated.webView
        }

        tab.onRequestCloseTab = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.closeTab(id: tab.id)
        }

        tab.onRequestNewTab = { [weak self] url in
            if let url {
                self?.newTab(url: url, select: true)
            } else {
                self?.isAddressBarFocused = true
            }
        }

        tab.onRequestPeek = { [weak self, weak tab] targetURL in
            guard let self = self, let tab = tab else { return }
            self.peek(targetURL, from: tab)
        }

        tab.onRequestDuplicateTab = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.newTab(url: tab.url, isIncognito: tab.isIncognito, select: true)
        }

        tab.onDidFocus = { [weak self, weak tab] in
            guard let self, let id = tab?.id else { return }
            if self.activeTabId != id && !(tab?.isGhost ?? false) {
                self.activeTabId = id
            }
        }

        if append && !tabs.contains(where: { $0.id == tab.id }) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                tabs.append(tab)
                if select && !tab.isGhost {
                    activeTabId = tab.id
                }
            }
        } else if select && !tab.isGhost {
            activeTabId = tab.id
        }

        ExtensionManager.shared.didOpenTab(tab)
        if select {
            ExtensionManager.shared.didActivateTab(tab)
        }
        enforceMemoryGovernor()
        persistSession()
    }

    /// Creates and appends a new tab.
    @discardableResult
    func newTab(
        url: URL? = nil,
        configuration: WKWebViewConfiguration? = nil,
        exactConfiguration: Bool = false,
        isIncognito: Bool = false,
        isGhost: Bool = false,
        select: Bool = true,
        lazy: Bool = false,
        spaceId: UUID? = nil
    ) -> Tab {
        // Prevent opening duplicate empty blank tabs (non-ghost only):
        // If requesting a blank new tab (url == nil) and a blank tab already exists, select it instead of duplicating.
        let effectiveIncognito = isIncognito || (isPrivateWindow && !isGhost)
        if url == nil && configuration == nil && !isGhost {
            if let active = activeTab, active.isBlank && active.isIncognito == effectiveIncognito && !active.isGhost {
                return active
            } else if let existingBlank = tabs.first(where: { $0.isBlank && $0.isIncognito == effectiveIncognito && !$0.isGhost }) {
                if select {
                    selectTab(id: existingBlank.id)
                }
                return existingBlank
            }
        }

        // Prevent opening duplicate settings tabs: switch to existing settings tab if present
        if let targetURL = url, targetURL.scheme == "dino", targetURL.host == "settings", !isGhost {
            if let existingSettings = tabs.first(where: { $0.isInternalPage && !$0.isGhost }) {
                if select {
                    selectTab(id: existingSettings.id)
                }
                return existingSettings
            }
        }

        let tab = Tab(initialURL: url, configuration: configuration, exactConfiguration: exactConfiguration, isIncognito: effectiveIncognito, isGhost: isGhost, lazy: lazy)
        tab.spaceId = spaceId ?? activeSpaceId
        attachTab(tab, select: select, append: true)
        return tab
    }

    // MARK: - Memory Governor (Tiered Tab Virtualization)
    static let maxActiveWarmTabs = 5
    static let maxHeadlessWarmTabs = 2

    /// Enforces the concurrency memory governor: preserves active and recent tabs in Hot/Warm tiers
    /// while virtualizing oldest idle background tabs to Cold tier to cap RAM usage.
    func enforceMemoryGovernor() {
        let limit = isHeadlessMode ? Self.maxHeadlessWarmTabs : Self.maxActiveWarmTabs
        guard tabs.count > limit else { return }
        let inactiveTabs = tabs.filter { tab in
            tab.id != activeTabId
                && tab.id != peekTab?.id
                && !splitPairs.contains(where: { $0.contains(tab.id) })
                && tab.tier != .cold
                && tab.webViewIfLoaded != nil
                && !tab.isBlank
                && !tab.isInternalPage
                && !tab.isPlayingAudio
        }
        .sorted(by: { $0.lastActiveTime > $1.lastActiveTime })
        let demoteCandidates = inactiveTabs.dropFirst(max(0, limit - 1))
        for tab in demoteCandidates {
            tab.dehydrateToCold()
        }
    }

    /// Creates and opens a new private / incognito tab with isolated ephemeral storage.
    @discardableResult
    func newIncognitoTab(url: URL? = nil) -> Tab {
        newTab(url: url, isIncognito: true, select: true, lazy: false)
    }

    /// Closes the specified tab with smooth spring removal.
    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        
        let isClosingActive = (activeTabId == id)
        let visibleIndex = visibleTabs.firstIndex(where: { $0.id == id })
        let tab = tabs[index]
        AgentPiPManager.shared.landIfTab(id: id)
        if !tab.isGhost && !tab.isIncognito && !tab.isBlank {
            recentlyClosedTabs.insert(ClosedTabSnapshot(url: tab.url, title: tab.title, isIncognito: tab.isIncognito), at: 0)
            if recentlyClosedTabs.count > 25 {
                recentlyClosedTabs.removeLast()
            }
        }
        let dataStoreToTrim = tabs.count <= 3 ? tab.webViewIfLoaded?.configuration.websiteDataStore : nil
        tabSnapshots.removeValue(forKey: id)
        tab.cleanup()
        ExtensionManager.shared.didCloseTab(id: id)
        if let ds = dataStoreToTrim {
            URLCache.shared.removeAllCachedResponses()
            Task { @MainActor in
                await ds.removeData(ofTypes: [WKWebsiteDataTypeMemoryCache], modifiedSince: .distantPast)
            }
        }

        // Dissolve any split pair containing this tab and record partner
        var nextActiveFromSplit: UUID? = nil
        if let pairIndex = splitPairs.firstIndex(where: { $0.contains(id) }) {
            let pair = splitPairs.remove(at: pairIndex)
            nextActiveFromSplit = pair.partner(of: id)
        }

        var nextActiveId: UUID? = nil
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            tabs.remove(at: index)

            // If the closed tab was active, choose split partner first, else adjacent visible tab in this space
            if isClosingActive {
                if let partnerId = nextActiveFromSplit, tabs.contains(where: { $0.id == partnerId }) {
                    nextActiveId = partnerId
                } else {
                    let visible = visibleTabs
                    if !visible.isEmpty {
                        let candidateIdx = min(visibleIndex ?? 0, visible.count - 1)
                        nextActiveId = visible[candidateIdx].id
                    }
                }
                activeTabId = nextActiveId
            }
            pruneEmptyGroups()
        }
        if let nextId = nextActiveId, let nextTab = tabs.first(where: { $0.id == nextId }) {
            nextTab.ensureLoaded()
            nextTab.hydrateToHot()
            nextTab.lastActiveTime = Date()
            ExtensionManager.shared.didActivateTab(nextTab)
        }
        persistSession()
    }

    /// Reopens the most recently closed tab (⇧⌘T).
    @discardableResult
    func reopenLastClosedTab() -> Tab? {
        guard !recentlyClosedTabs.isEmpty else { return nil }
        let snapshot = recentlyClosedTabs.removeFirst()
        return newTab(url: snapshot.url, isIncognito: snapshot.isIncognito, select: true)
    }

    func wireTabCallbacks(_ tab: Tab) {
        tab.onMediaPlaybackStateChanged = { [weak self] in
            Task { @MainActor [weak self] in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    self?.objectWillChange.send()
                }
            }
        }
        tab.onDidFinishNavigation = { [weak self] in
            self?.enforceMemoryGovernor()
        }
    }

    /// Selects a tab by ID with smooth content transition.
    func selectTab(id: UUID) {
        if isPickingSplit, let anchor = splitPickAnchor {
            if id != anchor.id, let partner = tabs.first(where: { $0.id == id }) {
                openSplit(partner, beside: anchor, on: splitPickSide.other)
                return
            } else if id == anchor.id {
                commitSplitPickWithNewTab(selectAnchor: true)
                return
            }
        }
        if tabs.contains(where: { $0.id == id }), activeTabId != id {
            let previousActiveId = activeTabId
            if !isHeadlessMode {
                captureActiveTabSnapshot()
            }
            withAnimation(.easeInOut(duration: 0.18)) {
                activeTabId = id
            }
            if let prev = tabs.first(where: { $0.id == previousActiveId }) {
                prev.checkMediaPlayback()
            }
            if let tab = tabs.first(where: { $0.id == id }) {
                if let targetSpace = tab.spaceId, targetSpace != activeSpaceId {
                    activeSpaceId = targetSpace
                }
                tab.ensureLoaded()
                tab.hydrateToHot()
                tab.lastActiveTime = Date()
                tab.checkMediaPlayback()
                ExtensionManager.shared.didActivateTab(tab)
            }
            enforceMemoryGovernor()
            persistSession()
        }
    }

    /// Captures an in-memory thumbnail of the active web tab for ⌃Tab quick switcher and zero-flash wake.
    func captureActiveTabSnapshot() {
        guard let current = activeTab, !current.isBlank, !current.isInternalPage, let wv = current.webViewIfLoaded else { return }
        wv.takeSnapshot(with: nil) { [weak self, weak current] image, _ in
            guard let self = self, let current = current, let image = image else { return }
            Task { @MainActor in
                self.tabSnapshots[current.id] = image
                if self.tabSnapshots.count > 24 {
                    let activeIDs = Set(self.tabs.map(\.id))
                    self.tabSnapshots = self.tabSnapshots.filter { activeIDs.contains($0.key) }
                }
            }
        }
    }

    /// Most recently used tabs in the active space (for ⌃Tab quick switcher).
    var recentTabsForActiveSpace: [Tab] {
        let activeID = activeSpaceId
        let inSpace = tabs.filter {
            !$0.isGhost && !$0.isBlank && ($0.spaceId == activeID || $0.isPinned)
        }
        return inSpace
            .sorted { $0.lastActiveTime > $1.lastActiveTime }
            .prefix(5)
            .map { $0 }
    }

    func startTabSwitch(backward: Bool = false) {
        let recents = recentTabsForActiveSpace
        guard recents.count > 1 else { return }
        captureActiveTabSnapshot()
        let initialIndex = backward ? recents.count - 1 : 1
        quickSwitcherPickedId = recents[min(initialIndex, recents.count - 1)].id
        isQuickSwitcherVisible = true
    }

    func cycleTabSwitch(forward: Bool = true) {
        let recents = recentTabsForActiveSpace
        guard !recents.isEmpty else { return }
        let currentIndex = recents.firstIndex(where: { $0.id == quickSwitcherPickedId }) ?? 0
        let nextIndex: Int
        if forward {
            nextIndex = (currentIndex + 1) % recents.count
        } else {
            nextIndex = (currentIndex + recents.count - 1) % recents.count
        }
        quickSwitcherPickedId = recents[nextIndex].id
    }

    func finishTabSwitch() {
        guard isQuickSwitcherVisible else { return }
        isQuickSwitcherVisible = false
        if let targetId = quickSwitcherPickedId {
            selectTab(id: targetId)
        }
        quickSwitcherPickedId = nil
    }

    func cancelTabSwitch() {
        isQuickSwitcherVisible = false
        quickSwitcherPickedId = nil
    }

    func pickTabSwitch(id: UUID) {
        quickSwitcherPickedId = id
    }

    /// Opens a link in an Arc-style floating peek preview over the current tab.
    func peek(_ url: URL, from sourceTab: Tab) {
        let page = Tab(initialURL: url, isIncognito: sourceTab.isIncognito)
        page.onRequestPeek = { [weak self, weak page] u in
            guard let self = self, let p = page else { return }
            self.peek(u, from: p)
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            self.peekTab = page
            self.peekFromTabId = sourceTab.id
        }
    }

    /// Dismisses the floating peek preview and tears down its temporary WebView.
    func closePeek() {
        let closing = peekTab
        withAnimation(.easeInOut(duration: 0.16)) {
            self.peekTab = nil
            self.peekFromTabId = nil
        }
        closing?.cleanup()
    }

    /// Promotes the peek preview to a full tab or split view pane.
    func keepPeek(beside: Bool = false) {
        guard let page = peekTab else { return }
        let fromId = peekFromTabId
        withAnimation(.easeInOut(duration: 0.16)) {
            self.peekTab = nil
            self.peekFromTabId = nil
        }
        page.spaceId = activeSpaceId
        attachTab(page, select: !beside, append: true)
        if beside, let fromId = fromId, let fromTab = tabs.first(where: { $0.id == fromId }) {
            splitTab(primaryId: fromTab.id, secondaryId: page.id)
        } else {
            selectTab(id: page.id)
        }
    }

    /// Reorders a tab by ID relative to another tab ID in `tabs`.
    func moveTab(id sourceId: UUID, before targetId: UUID) {
        guard sourceId != targetId,
              let sourceIndex = tabs.firstIndex(where: { $0.id == sourceId }),
              let targetIndex = tabs.firstIndex(where: { $0.id == targetId }) else { return }
        moveTab(from: sourceIndex, to: targetIndex)
    }

    /// Reorders a tab from one index to another with animated sliding.
    func moveTab(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              tabs.indices.contains(sourceIndex),
              tabs.indices.contains(destinationIndex) else { return }
        
        var updated = tabs
        let tab = updated.remove(at: sourceIndex)
        updated.insert(tab, at: destinationIndex)
        tabs = updated
        persistSession()
    }

    /// Selects the previous visible tab in the active space (⌘{).
    func selectPreviousTab() {
        let visible = visibleTabs
        guard visible.count > 1,
              let currentId = activeTabId,
              let currentIndex = visible.firstIndex(where: { $0.id == currentId }) else { return }
        let prevIndex = (currentIndex - 1 + visible.count) % visible.count
        selectTab(id: visible[prevIndex].id)
    }

    /// Selects the next visible tab in the active space (⌘}).
    func selectNextTab() {
        let visible = visibleTabs
        guard visible.count > 1,
              let currentId = activeTabId,
              let currentIndex = visible.firstIndex(where: { $0.id == currentId }) else { return }
        let nextIndex = (currentIndex + 1) % visible.count
        selectTab(id: visible[nextIndex].id)
    }

    // MARK: - Navigation convenience forwards
    func goBack() {
        activeTab?.goBack()
    }

    func goForward() {
        activeTab?.goForward()
    }

    func reload() {
        activeTab?.reload()
    }

    /// Focuses the Omnibox address bar to edit the current tab's URL (pre-filling active URL if available).
    func focusAddressBar(prefill: Bool = true) {
        let current = peekTab ?? activeTab
        let hasURL = current?.url != nil && !(current?.isBlank ?? true)
        isEditingCurrentURL = prefill && hasURL
        isAddressBarFocused = true
    }

    /// Opens the Omnibox cleared for creating a new tab (e.g. ⌘T or clicking + New tab).
    func openNewTabOmnibox() {
        isEditingCurrentURL = false
        isAddressBarFocused = true
    }

    /// Opens or switches to the settings internal page (dino://settings).
    func openSettings(section: String? = nil) {
        if let section = section {
            SettingsStore.shared.activeSection = section
        }
        let settingsURL = URL(string: "dino://settings")!
        if let existing = tabs.first(where: { $0.isInternalPage }) {
            selectTab(id: existing.id)
        } else if let current = activeTab, current.isBlank {
            current.load(url: settingsURL)
        } else {
            newTab(url: settingsURL, select: true)
        }
    }

    /// Toggles bookmark state for the specified tab (defaults to active tab).
    func toggleBookmark(for targetTab: Tab? = nil) {
        guard let tab = targetTab ?? activeTab,
              let urlString = tab.url?.absoluteString,
              !tab.isBlank, !tab.isInternalPage, !urlString.isEmpty, urlString != "about:blank" else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            if SettingsStore.shared.isBookmarked(urlString) {
                SettingsStore.shared.removeBookmark(url: urlString)
            } else {
                let title = tab.title.isEmpty ? (tab.url?.host ?? urlString) : tab.title
                SettingsStore.shared.addBookmark(title: title, url: urlString)
            }
        }
    }

    /// Opens a bookmark in the current or new tab.
    func openBookmark(_ bookmark: Bookmark) {
        if let destination = URL(string: bookmark.url) {
            if destination.scheme == "dino" && destination.host == "settings" {
                openSettings()
            } else if let current = activeTab, current.isBlank {
                current.load(url: destination)
            } else {
                newTab(url: destination, select: true)
            }
        }
    }

    // MARK: - Window Fullscreen & Menu Bar Glide

    func setFullScreen(_ on: Bool) {
        if !on {
            menuBarDrop = 0
        }
    }

    func menuBarMoved(to drop: CGFloat, animated: Bool) {
        guard drop != menuBarDrop else { return }
        let glide = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if glide {
            withAnimation(.easeOut(duration: 0.2)) {
                self.menuBarDrop = drop
            }
        } else {
            self.menuBarDrop = drop
        }
    }
}
