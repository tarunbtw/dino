//
//  SessionManager.swift
//  dino
//
//  Created by tarun on 10/12/26.
//

import Foundation

extension FileManager {
    /// Guaranteed ~/Library/Application Support/dino directory URL.
    static var dinoApplicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dinoDir = base.appendingPathComponent("dino", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dinoDir.path) {
            try? FileManager.default.createDirectory(at: dinoDir, withIntermediateDirectories: true)
        }
        return dinoDir
    }
}

/// Metadata snapshot for a single tab during session persistence.
struct StoredTabRecord: Codable {
    let url: URL
    let spaceId: UUID?
    let place: Tab.TabPlace
    let groupId: UUID?
    let homeURL: URL?
}

/// Persisted state for a single browser window.
struct StoredWindowSession: Codable {
    let id: UUID
    let tabs: [StoredTabRecord]
    let groups: [TabGroup]
    let activeSpaceId: UUID?
    let activeTabIndex: Int?
}

/// Structured session container.
struct StoredSession: Codable {
    let tabs: [StoredTabRecord]
    let groups: [TabGroup]
    let spaces: [Space]?
    let activeSpaceId: UUID?
    let windows: [StoredWindowSession]?

    init(
        tabs: [StoredTabRecord],
        groups: [TabGroup],
        spaces: [Space]? = nil,
        activeSpaceId: UUID? = nil,
        windows: [StoredWindowSession]? = nil
    ) {
        self.tabs = tabs
        self.groups = groups
        self.spaces = spaces
        self.activeSpaceId = activeSpaceId
        self.windows = windows
    }
}

/// Coordinates persisting and restoring open tabs across app launches.
@MainActor
final class SessionManager {
    static let shared = SessionManager()

    private static var sessionFileURL: URL {
        FileManager.dinoApplicationSupportDirectory.appendingPathComponent("session.json")
    }

    private init() {}

    /// Saves the current list of open tabs, groups, and spaces to disk.
    func save(
        tabs: [Tab],
        groups: [TabGroup] = [],
        spaces: [Space] = [],
        activeSpaceId: UUID? = nil,
        activeTabId: UUID? = nil
    ) {
        let records = tabs.compactMap { tab -> StoredTabRecord? in
            guard !tab.isIncognito, let url = tab.url, url.scheme == "http" || url.scheme == "https" else { return nil }
            return StoredTabRecord(
                url: url,
                spaceId: tab.spaceId,
                place: tab.place,
                groupId: tab.groupId,
                homeURL: tab.homeURL
            )
        }

        let hasCustomSpaces = spaces != Space.defaultSpaces && !spaces.isEmpty
        guard !records.isEmpty || !groups.isEmpty || hasCustomSpaces || activeSpaceId != Space.defaultFirstID else {
            let url = SessionManager.sessionFileURL
            Self.ioQueue.async {
                try? FileManager.default.removeItem(at: url)
            }
            return
        }

        let session = StoredSession(
            tabs: records,
            groups: groups,
            spaces: spaces.isEmpty ? nil : spaces,
            activeSpaceId: activeSpaceId
        )
        writeSession(session)
    }

    /// Saves all open multi-window sessions atomically alongside backwards-compatible primary window fields.
    func saveWindows(
        _ windows: [StoredWindowSession],
        primaryTabs: [Tab],
        primaryGroups: [TabGroup],
        spaces: [Space],
        activeSpaceId: UUID?
    ) {
        let primaryRecords = primaryTabs.compactMap { tab -> StoredTabRecord? in
            guard !tab.isIncognito, let url = tab.url, url.scheme == "http" || url.scheme == "https" else { return nil }
            return StoredTabRecord(
                url: url,
                spaceId: tab.spaceId,
                place: tab.place,
                groupId: tab.groupId,
                homeURL: tab.homeURL
            )
        }
        let hasCustomSpaces = spaces != Space.defaultSpaces && !spaces.isEmpty
        let hasAnyTabs = windows.contains { !$0.tabs.isEmpty }
        let hasAnyGroups = !primaryGroups.isEmpty || windows.contains { !$0.groups.isEmpty }
        guard hasAnyTabs || hasAnyGroups || windows.count > 1 || hasCustomSpaces || activeSpaceId != Space.defaultFirstID else {
            let url = SessionManager.sessionFileURL
            Self.ioQueue.async {
                try? FileManager.default.removeItem(at: url)
            }
            return
        }

        let session = StoredSession(
            tabs: primaryRecords,
            groups: primaryGroups,
            spaces: spaces.isEmpty ? nil : spaces,
            activeSpaceId: activeSpaceId,
            windows: windows
        )
        writeSession(session)
    }

    private static let ioQueue = DispatchQueue(label: "dino.session.io", qos: .utility)

    private func writeSession(_ session: StoredSession) {
        let url = SessionManager.sessionFileURL
        guard let data = try? JSONEncoder().encode(session) else { return }
        Self.ioQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Loads previously open tab URLs from disk.
    func restore() -> [URL] {
        let url = SessionManager.sessionFileURL
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let session = try? JSONDecoder().decode(StoredSession.self, from: data) {
            return session.tabs.map(\.url)
        }
        if let urls = try? JSONDecoder().decode([URL].self, from: data) {
            return urls
        }
        if let legacy = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            return legacy.compactMap { ($0["url"] as? String).flatMap(URL.init(string:)) }
        }
        return []
    }

    /// Restores full session snapshot if available.
    func restoreSession() -> StoredSession? {
        let url = SessionManager.sessionFileURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }
}
