//
//  SettingsStore.swift
//  dino
//
//  Created by tarun on 11/10/26.
//

import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let dinoThemeDidChange = Notification.Name("dinoThemeDidChange")
}

/// Central store for app preferences, appearance customizations, and bookmarks.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    // MARK: - Auto-detected Local Browsers ("Bring Things Over")

    struct LocalBrowserSource: Identifiable {
        let id: String
        let name: String
        let bookmarksURL: URL
    }

    /// Automatically scans standard macOS library paths for existing browsers on-device.
    var detectedBrowserSources: [LocalBrowserSource] {
        let home = DinoVersion.homeDirectoryURL
        let definitions: [(id: String, name: String, path: String)] = [
            ("chrome", "Google Chrome", "Library/Application Support/Google/Chrome/Default/Bookmarks"),
            ("arc", "Arc", "Library/Application Support/Arc/User Data/Default/Bookmarks"),
            ("brave", "Brave", "Library/Application Support/BraveSoftware/Brave-Browser/Default/Bookmarks"),
            ("edge", "Microsoft Edge", "Library/Application Support/Microsoft Edge/Default/Bookmarks")
        ]
        return definitions.compactMap { item in
            let url = home.appendingPathComponent(item.path)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return LocalBrowserSource(id: item.id, name: item.name, bookmarksURL: url)
        }
    }

    private func presentAlert(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void = { _ in }) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            let response = alert.runModal()
            completion(response)
        }
    }

    /// Native macOS prompt to bring bookmarks over from installed browsers or files.
    func promptBringThingsOver() {
        let sources = detectedBrowserSources
        let alert = NSAlert()
        alert.messageText = "Bring Things Over"
        alert.informativeText = "Import bookmarks directly from your existing browsers into Dino."
        alert.alertStyle = .informational

        for src in sources {
            alert.addButton(withTitle: "Import \(src.name)")
        }
        alert.addButton(withTitle: "Choose File...")
        alert.addButton(withTitle: "Cancel")

        presentAlert(alert) { [weak self] response in
            guard let self else { return }
            let buttonIndex = response.rawValue - 1000
            if buttonIndex < sources.count {
                let selectedSource = sources[buttonIndex]
                Task.detached(priority: .userInitiated) {
                    let count = await self.importBookmarksOffMain(from: selectedSource.bookmarksURL)
                    await MainActor.run {
                        self.showImportResultAlert(count: count, sourceName: selectedSource.name)
                    }
                }
            } else if buttonIndex == sources.count {
                let panel = NSOpenPanel()
                panel.title = "Import Bookmarks File"
                panel.prompt = "Import"
                panel.allowedContentTypes = [.html, .json, .plainText]
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false

                let startPanel: (@escaping (NSApplication.ModalResponse) -> Void) -> Void = { handler in
                    if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                        panel.beginSheetModal(for: window, completionHandler: handler)
                    } else {
                        panel.begin(completionHandler: handler)
                    }
                }
                startPanel { [weak self] panelResponse in
                    guard let self, panelResponse == .OK, let fileURL = panel.url else { return }
                    Task.detached(priority: .userInitiated) {
                        let count = await self.importBookmarksOffMain(from: fileURL)
                        await MainActor.run {
                            self.showImportResultAlert(count: count, sourceName: fileURL.lastPathComponent)
                        }
                    }
                }
            }
        }
    }

    private func showImportResultAlert(count: Int, sourceName: String) {
        let alert = NSAlert()
        alert.messageText = count > 0 ? "Import Complete" : "No New Bookmarks"
        alert.informativeText = count > 0
            ? "Successfully imported \(count) bookmark\(count == 1 ? "" : "s") from \(sourceName)."
            : "No new unique bookmarks were found in \(sourceName)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Done")
        presentAlert(alert)
    }

    // MARK: - Backdrop Preferences
    static let backingDefaults: UserDefaults = {
        if DinoApp.isUITesting {
            let suite = "tarun.dino.uitesting.\(getpid())"
            let ud = UserDefaults(suiteName: suite) ?? .standard
            ud.removePersistentDomain(forName: suite)
            return ud
        }
        return .standard
    }()

    @Published private(set) var cachedBackdropImage: NSImage? = nil

    @AppStorage("dino.customBackdropPath", store: SettingsStore.backingDefaults) var customBackdropPath: String = "" {
        didSet {
            reloadBackdropImage()
            objectWillChange.send()
        }
    }

    func reloadBackdropImage() {
        let path = customBackdropPath
        guard !path.isEmpty,
              FileManager.default.fileExists(atPath: path),
              let img = NSImage(contentsOfFile: path) else {
            cachedBackdropImage = nil
            return
        }
        cachedBackdropImage = img
    }

    private var backdropDirectoryURL: URL {
        DinoVersion.homeDirectoryURL
            .appendingPathComponent(".dino/backdrop", isDirectory: true)
    }

    func setCustomBackdrop(from sourceURL: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: backdropDirectoryURL, withIntermediateDirectories: true)
        if let existing = try? fm.contentsOfDirectory(at: backdropDirectoryURL, includingPropertiesForKeys: nil) {
            for item in existing { try? fm.removeItem(at: item) }
        }
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let destURL = backdropDirectoryURL.appendingPathComponent("stage-\(UUID().uuidString.prefix(8)).\(ext)")
        do {
            try fm.copyItem(at: sourceURL, to: destURL)
            customBackdropPath = destURL.path
        } catch {
            NSLog("[dino] Failed to copy custom backdrop: %@", error.localizedDescription)
        }
    }

    func resetCustomBackdrop() {
        let fm = FileManager.default
        if let existing = try? fm.contentsOfDirectory(at: backdropDirectoryURL, includingPropertiesForKeys: nil) {
            for item in existing { try? fm.removeItem(at: item) }
        }
        customBackdropPath = ""
    }

    // MARK: - Appearance Preferences
    @AppStorage("dino.theme", store: SettingsStore.backingDefaults) var theme: String = "dark" {
        didSet {
            applyTheme()
            objectWillChange.send()
        }
    }

    @AppStorage("dino.searchEngine", store: SettingsStore.backingDefaults) var searchEngine: String = "duckduckgo" {
        didSet { objectWillChange.send() }
    }
    @AppStorage("dino.searchSuggestions", store: SettingsStore.backingDefaults) var searchSuggestions: Bool = false {
        didSet { objectWillChange.send() }
    }
    @AppStorage("dino.monoWindowControls", store: SettingsStore.backingDefaults) var useMonoWindowControls: Bool = true {
        didSet { objectWillChange.send() }
    }
    @AppStorage("dino.grayInactiveWindows", store: SettingsStore.backingDefaults) var grayOutInactiveWindows: Bool = true {
        didSet { objectWillChange.send() }
    }

    // MARK: - Tab Layout & Sidebar Preferences
    enum SidebarLayoutMode: String, CaseIterable, Identifiable {
        case expanded
        case collapsed
        case compact
        var id: String { rawValue }
    }

    @AppStorage("dino.sidebarLayoutMode", store: SettingsStore.backingDefaults) var sidebarLayoutModeRaw: String = "expanded" {
        didSet {
            let collapsed = (sidebarLayoutMode != .expanded)
            if isSidebarCollapsed != collapsed {
                isSidebarCollapsed = collapsed
            }
            objectWillChange.send()
        }
    }

    var sidebarLayoutMode: SidebarLayoutMode {
        get { SidebarLayoutMode(rawValue: sidebarLayoutModeRaw) ?? (isSidebarCollapsed ? .collapsed : .expanded) }
        set { sidebarLayoutModeRaw = newValue.rawValue }
    }

    @AppStorage("dino.isSidebarCollapsed", store: SettingsStore.backingDefaults) var isSidebarCollapsed: Bool = false {
        didSet { objectWillChange.send() }
    }

    @AppStorage("dino.sidebarOnRight", store: SettingsStore.backingDefaults) var sidebarOnRight: Bool = false {
        didSet { objectWillChange.send() }
    }

    @AppStorage("dino.showNewTabTop", store: SettingsStore.backingDefaults) var showNewTabAtTop: Bool = true {
        didSet { objectWillChange.send() }
    }

    @AppStorage("dino.sidebarWidth", store: SettingsStore.backingDefaults) var sidebarWidth: Double = 240 {
        didSet { objectWillChange.send() }
    }

    func toggleSidebarCollapsed() {
        withAnimation(Theme.Motion.compactSpring) {
            sidebarLayoutMode = (sidebarLayoutMode == .expanded) ? .collapsed : .expanded
        }
    }

    func toggleCompactMode() {
        withAnimation(Theme.Motion.compactSpring) {
            sidebarLayoutMode = (sidebarLayoutMode == .compact) ? .expanded : .compact
        }
    }

    func cycleSidebarMode() {
        withAnimation(Theme.Motion.compactSpring) {
            switch sidebarLayoutMode {
            case .expanded: sidebarLayoutMode = .collapsed
            case .collapsed: sidebarLayoutMode = .compact
            case .compact: sidebarLayoutMode = .expanded
            }
        }
    }

    @AppStorage("dino.profileColorHex", store: SettingsStore.backingDefaults) var profileColorHex: String = "#007AFF" {
        didSet { objectWillChange.send() }
    }

    @AppStorage("dino.profileName", store: SettingsStore.backingDefaults) var profileName: String = "Personal" {
        didSet { objectWillChange.send() }
    }

    // MARK: - Navigation State
    @AppStorage("dino.settings.activeSection", store: SettingsStore.backingDefaults) var activeSection: String = "General" {
        didSet { objectWillChange.send() }
    }

    // MARK: - First-Run / Onboarding State
    @AppStorage("dino.hasCompletedOnboarding", store: SettingsStore.backingDefaults) var hasCompletedOnboarding: Bool = false {
        didSet { objectWillChange.send() }
    }
    @AppStorage("dino.hasSeenQuickShortcutsCard", store: SettingsStore.backingDefaults) var hasSeenQuickShortcutsCard: Bool = false {
        didSet { objectWillChange.send() }
    }

    // MARK: - Bookmarks State
    @Published var bookmarks: [Bookmark] = []

    private let bookmarksKey = "dino.bookmarks.json"

    init() {
        loadBookmarks()
        reloadBackdropImage()
        applyTheme()
    }

    var currentAppearance: NSAppearance? {
        switch theme {
        case "light": return NSAppearance(named: .aqua)
        case "system": return nil
        default: return NSAppearance(named: .darkAqua)
        }
    }

    func applyTheme() {
        let appAppearance = currentAppearance
        NSApp.appearance = appAppearance
        for window in NSApp.windows {
            window.appearance = appAppearance
        }
        NotificationCenter.default.post(name: .dinoThemeDidChange, object: appAppearance)
    }

    // MARK: - Color & Theme Resolvers
    var colorScheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    var accentColor: Color {
        Color.accentColor
    }

    var searchEngineName: String {
        switch searchEngine {
        case "google": return "Google"
        case "kagi": return "Kagi"
        case "bing": return "Bing"
        default: return "DuckDuckGo"
        }
    }

    var searchEngineLabel: String {
        switch searchEngine {
        case "google": return "Google"
        case "kagi": return "Kagi"
        case "bing": return "Bing"
        default: return "DuckDuckGo (Privacy)"
        }
    }

    var searchEngineBaseURL: String {
        switch searchEngine {
        case "google": return "https://www.google.com/search?q="
        case "kagi": return "https://kagi.com/search?q="
        case "bing": return "https://www.bing.com/search?q="
        default: return "https://duckduckgo.com/?q="
        }
    }

    // MARK: - Bookmark Operations
    private func normalizeURL(_ url: String) -> String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    func isBookmarked(_ urlString: String) -> Bool {
        let target = normalizeURL(urlString)
        guard !target.isEmpty else { return false }
        return bookmarks.contains { normalizeURL($0.url) == target }
    }

    func addBookmark(title: String, url: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty, !isBookmarked(cleanURL) else { return }

        let newBookmark = Bookmark(
            title: cleanTitle.isEmpty ? cleanURL : cleanTitle,
            url: cleanURL
        )
        bookmarks.append(newBookmark)
        saveBookmarks()
    }

    func removeBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        saveBookmarks()
    }

    func removeBookmark(url urlString: String) {
        let target = normalizeURL(urlString)
        guard !target.isEmpty else { return }
        bookmarks.removeAll { normalizeURL($0.url) == target }
        saveBookmarks()
    }

    private func importBookmarksOffMain(from fileURL: URL) async -> Int {
        let data = await Task.detached(priority: .userInitiated) {
            try? Data(contentsOf: fileURL)
        }.value
        guard let data else { return 0 }
        return importBookmarksData(data)
    }

    /// Imports bookmarks from an HTML export (Chrome/Firefox/Safari) or Chrome JSON file.
    /// Returns the number of newly added bookmarks.
    @discardableResult
    func importBookmarks(from fileURL: URL) -> Int {
        guard let data = try? Data(contentsOf: fileURL) else { return 0 }
        return importBookmarksData(data)
    }

    private func importBookmarksData(_ data: Data) -> Int {

        var imported: [(title: String, url: String)] = []

        // 1. Try Chrome JSON format
        if let jsonBookmarks = parseJSONBookmarks(data), !jsonBookmarks.isEmpty {
            imported = jsonBookmarks
        } else if let htmlContent = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
            // 2. Try Netscape HTML Bookmarks format (used by Chrome, Firefox, Safari)
            imported = parseHTMLBookmarks(htmlContent)
        }

        var addedCount = 0
        for item in imported {
            let cleanURL = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanURL.isEmpty, !isBookmarked(cleanURL) else { continue }
            let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            bookmarks.append(Bookmark(
                title: cleanTitle.isEmpty ? cleanURL : cleanTitle,
                url: cleanURL
            ))
            addedCount += 1
        }

        if addedCount > 0 {
            saveBookmarks()
        }
        return addedCount
    }

    private func parseHTMLBookmarks(_ content: String) -> [(title: String, url: String)] {
        var results: [(title: String, url: String)] = []
        let pattern = #"(?i)<a\s+[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)<\/a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let nsRange = NSRange(content.startIndex..<content.endIndex, in: content)
        let matches = regex.matches(in: content, options: [], range: nsRange)

        for match in matches {
            if match.numberOfRanges >= 3,
               let urlRange = Range(match.range(at: 1), in: content),
               let titleRange = Range(match.range(at: 2), in: content) {
                let url = String(content[urlRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                var title = String(content[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                title = title.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                let entities = [("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
                for (entity, char) in entities {
                    title = title.replacingOccurrences(of: entity, with: char)
                }

                if !url.isEmpty, !url.lowercased().hasPrefix("javascript:") {
                    results.append((title: title.isEmpty ? url : title, url: url))
                }
            }
        }
        return results
    }

    private func parseJSONBookmarks(_ data: Data) -> [(title: String, url: String)]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var results: [(title: String, url: String)] = []

        func extractChildren(from dict: [String: Any]) {
            // Chrome format: "url": "..." and "name": "..."
            if let url = dict["url"] as? String, let name = dict["name"] as? String {
                results.append((title: name, url: url))
            }
            // Firefox JSON format: "uri": "..." and "title": "..."
            if let uri = dict["uri"] as? String {
                let title = (dict["title"] as? String) ?? uri
                results.append((title: title, url: uri))
            }

            if let children = dict["children"] as? [[String: Any]] {
                for child in children {
                    extractChildren(from: child)
                }
            }
        }

        if let roots = json["roots"] as? [String: Any] {
            // Chrome JSON format
            for (_, rootVal) in roots {
                if let rootDict = rootVal as? [String: Any] {
                    extractChildren(from: rootDict)
                }
            }
        } else {
            // Firefox JSON backup format
            extractChildren(from: json)
        }

        return results.isEmpty ? nil : results
    }

    private func loadBookmarks() {
        if let data = UserDefaults.standard.data(forKey: bookmarksKey),
           let decoded = try? JSONDecoder().decode([Bookmark].self, from: data) {
            self.bookmarks = decoded
        } else {
            // Default developer bookmarks
            self.bookmarks = [
                Bookmark(title: "GitHub", url: "https://github.com"),
                Bookmark(title: "Hacker News", url: "https://news.ycombinator.com"),
                Bookmark(title: "Apple Developer", url: "https://developer.apple.com")
            ]
            saveBookmarks()
        }
    }

    private func saveBookmarks() {
        if let encoded = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(encoded, forKey: bookmarksKey)
        }
    }
}

// MARK: - Color Hex Conversion
extension Color {
    init(hex: String, fallback: Color = Color(nsColor: .windowBackgroundColor)) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") {
            clean.removeFirst()
        }
        guard clean.count == 6, let intVal = UInt64(clean, radix: 16) else {
            self = fallback
            return
        }
        let r = Double((intVal >> 16) & 0xFF) / 255.0
        let g = Double((intVal >> 8) & 0xFF) / 255.0
        let b = Double(intVal & 0xFF) / 255.0
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

