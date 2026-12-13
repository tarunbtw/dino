//
//  AppWindowCoordinator.swift
//  dino
//
//  Created for Dino Browser.
//  Coordinates multi-window BrowserStore lifecycles, active window focus,
//  and unified multi-window SessionManager persistence.
//

import AppKit
import Combine
import SwiftUI

private final class WeakNSWindowBox {
    weak var window: NSWindow?
    init(_ window: NSWindow) { self.window = window }
}

@MainActor
final class AppWindowCoordinator: ObservableObject {
    static let shared = AppWindowCoordinator()

    private var stores: [UUID: BrowserStore] = [:]
    private var orderedIds: [UUID] = []
    private var windowBoxes: [UUID: WeakNSWindowBox] = [:]
    private var windowIdByObject: [ObjectIdentifier: UUID] = [:]

    private var pendingRestoredWindows: [UUID: StoredWindowSession] = [:]
    private var pendingPrivateWindows: Set<UUID> = []
    private var sharedSpaces: [Space] = Space.defaultSpaces
    private var extraLaunchWindowIDs: [UUID] = []
    private var hasBootstrappedSession: Bool = false

    @Published private(set) var activeWindowId: UUID? = nil

    var onOpenWindowRequested: ((UUID) -> Void)?

    private init() {}

    var allStores: [BrowserStore] {
        orderedIds.compactMap { stores[$0] }
    }

    var windowCount: Int {
        orderedIds.count
    }

    var activeStore: BrowserStore? {
        if let activeId = activeWindowId, let active = stores[activeId] {
            return active
        }
        if let keyWindow = NSApp.keyWindow,
           let matchedId = windowIdByObject[ObjectIdentifier(keyWindow)],
           let matched = stores[matchedId] {
            return matched
        }
        return orderedIds.first.flatMap { stores[$0] }
    }

    /// Provides the window identifier for SwiftUI `WindowGroup` default launch value.
    func nextLaunchWindowID() -> UUID {
        bootstrapFromSessionIfNeeded()
        if let existing = orderedIds.first, !windowBoxes.keys.contains(existing) {
            return existing
        }
        return createWindowID()
    }

    /// Creates a new empty window session ID ready for `openWindow(id:value:)`.
    func createWindowID() -> UUID {
        let id = UUID()
        if !orderedIds.contains(id) {
            orderedIds.append(id)
        }
        return id
    }

    /// Opens a brand-new GUI browser window via SwiftUI `openWindow`.
    @discardableResult
    func requestNewWindow(isPrivate: Bool = false) -> UUID {
        let id = createWindowID()
        if isPrivate {
            pendingPrivateWindows.insert(id)
        }
        if let onOpenWindowRequested {
            onOpenWindowRequested(id)
        }
        return id
    }

    /// Restores extra windows saved from the previous multi-window session.
    func dequeueExtraLaunchWindowIDs() -> [UUID] {
        let pending = extraLaunchWindowIDs
        extraLaunchWindowIDs.removeAll()
        return pending
    }

    private func bootstrapFromSessionIfNeeded() {
        guard !hasBootstrappedSession else { return }
        hasBootstrappedSession = true

        guard !DinoApp.isUITesting, let session = SessionManager.shared.restoreSession() else {
            _ = createWindowID()
            return
        }

        if let savedSpaces = session.spaces, !savedSpaces.isEmpty {
            sharedSpaces = savedSpaces
        }

        if let savedWindows = session.windows, !savedWindows.isEmpty {
            for (idx, win) in savedWindows.enumerated() {
                orderedIds.append(win.id)
                pendingRestoredWindows[win.id] = win
                if idx > 0 {
                    extraLaunchWindowIDs.append(win.id)
                }
            }
            return
        }

        // Legacy single-window session upgrade
        let firstId = createWindowID()
        let activeTabIndex = session.tabs.isEmpty ? nil : 0
        let legacyWin = StoredWindowSession(
            id: firstId,
            tabs: session.tabs,
            groups: session.groups,
            activeSpaceId: session.activeSpaceId,
            activeTabIndex: activeTabIndex
        )
        pendingRestoredWindows[firstId] = legacyWin
    }

    /// Returns or initializes the `BrowserStore` for a specific window ID.
    func store(for windowId: UUID) -> BrowserStore {
        if let existing = stores[windowId] {
            return existing
        }

        let restored = pendingRestoredWindows.removeValue(forKey: windowId)
        let isPrivate = pendingPrivateWindows.remove(windowId) != nil
        let spacesSnapshot = activeStore?.spaces ?? sharedSpaces
        let created = BrowserStore(
            windowId: windowId,
            restoredWindow: restored,
            isPrivate: isPrivate,
            sharedSpaces: spacesSnapshot,
            managedByCoordinator: true
        )
        stores[windowId] = created
        if !orderedIds.contains(windowId) {
            orderedIds.append(windowId)
        }
        if activeWindowId == nil {
            activeWindowId = windowId
        }
        return created
    }

    func store(withId windowId: UUID) -> BrowserStore? {
        stores[windowId]
    }

    func window(for windowId: UUID) -> NSWindow? {
        windowBoxes[windowId]?.window
    }

    func registerWindow(_ nsWindow: NSWindow, for windowId: UUID) {
        windowBoxes[windowId] = WeakNSWindowBox(nsWindow)
        windowIdByObject[ObjectIdentifier(nsWindow)] = windowId
        if nsWindow.isKeyWindow || activeWindowId == nil {
            didBecomeKey(windowId)
        }
    }

    func registerHeadlessStore(_ store: BrowserStore, window: NSWindow) {
        stores[store.windowId] = store
        if !orderedIds.contains(store.windowId) {
            orderedIds.append(store.windowId)
        }
        registerWindow(window, for: store.windowId)
        activeWindowId = store.windowId
    }

    func didBecomeKey(_ windowId: UUID) {
        activeWindowId = windowId
        if let store = stores[windowId] {
            ExtensionManager.shared.didFocusWindow(for: store, nsWindow: windowBoxes[windowId]?.window)
        }
    }

    func focusWindow(id windowId: UUID) -> Bool {
        guard let nsWindow = windowBoxes[windowId]?.window else { return false }
        nsWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        didBecomeKey(windowId)
        return true
    }

    func closeWindow(id windowId: UUID) -> Bool {
        guard let nsWindow = windowBoxes[windowId]?.window else { return false }
        nsWindow.performClose(nil)
        return true
    }

    /// Called right when an NSWindow closes (`windowWillClose`).
    func handleWindowClosed(_ nsWindow: NSWindow) {
        let objId = ObjectIdentifier(nsWindow)
        guard let windowId = windowIdByObject.removeValue(forKey: objId) else { return }

        // Save all open windows BEFORE dropping the last window so reopening restores its tabs.
        if orderedIds.count <= 1 {
            persistAllWindows()
        }

        windowBoxes.removeValue(forKey: windowId)
        orderedIds.removeAll { $0 == windowId }
        if let closedStore = stores.removeValue(forKey: windowId) {
            sharedSpaces = closedStore.spaces
            closedStore.cleanup()
        }

        if activeWindowId == windowId {
            activeWindowId = orderedIds.first
            if let nextId = activeWindowId, let nextStore = stores[nextId] {
                ExtensionManager.shared.didFocusWindow(for: nextStore, nsWindow: windowBoxes[nextId]?.window)
            }
        }

        if !orderedIds.isEmpty {
            persistAllWindows()
        }
    }

    /// Saves every active GUI window cleanly into `session.json` so windows never overwrite each other.
    func persistAllWindows() {
        var windowSnapshots: [StoredWindowSession] = []
        var primaryTabs: [Tab] = []
        var primaryGroups: [TabGroup] = []
        var primarySpaceId: UUID? = nil
        var primarySpaces: [Space] = sharedSpaces

        for id in orderedIds {
            guard let store = stores[id], !store.isBatchUpdating, !store.isPrivateWindow else { continue }
            let persistentTabs = store.tabs.filter { !$0.isGhost && !$0.isIncognito }
            let records: [StoredTabRecord] = persistentTabs.compactMap { tab in
                guard let url = tab.url, url.scheme == "http" || url.scheme == "https" else { return nil }
                return StoredTabRecord(
                    url: url,
                    spaceId: tab.spaceId,
                    place: tab.place,
                    groupId: tab.groupId,
                    homeURL: tab.homeURL
                )
            }
            let activeIdx = persistentTabs.firstIndex(where: { $0.id == store.activeTabId })
            if windowSnapshots.isEmpty {
                primaryTabs = persistentTabs
                primaryGroups = store.tabGroups
                primarySpaceId = store.activeSpaceId
            }
            if id == activeWindowId {
                primarySpaces = store.spaces
            }
            windowSnapshots.append(StoredWindowSession(
                id: id,
                tabs: records,
                groups: store.tabGroups,
                activeSpaceId: store.activeSpaceId,
                activeTabIndex: activeIdx
            ))
        }
        sharedSpaces = primarySpaces

        guard !DinoApp.isUITesting, !windowSnapshots.isEmpty else { return }
        SessionManager.shared.saveWindows(
            windowSnapshots,
            primaryTabs: primaryTabs,
            primaryGroups: primaryGroups,
            spaces: primarySpaces,
            activeSpaceId: primarySpaceId
        )
    }
}
