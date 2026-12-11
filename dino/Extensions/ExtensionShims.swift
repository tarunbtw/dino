import AppKit
import WebKit
import Combine
import NaturalLanguage
import UserNotifications
import CryptoKit

// Chrome API shims and native message bridge for WebExtensions running inside WKWebExtensionController.
@available(macOS 15.4, *)
@MainActor
enum ExtensionShims {
    /// Native message application identifier handled by Dino.
    static let application = "dino"
    nonisolated static let file = "dino-shim.js"
    /// First-line marker of a service worker carrying the shim.
    nonisolated static let marker = "/* Dino: Chrome APIs WebKit lacks, filled in (ExtensionShims.swift) */"
    nonisolated static let ender = "/* Dino: end of shim */"

    // MARK: - Staging & Preparation

    nonisolated static let stamp = ".dino-shim"
    nonisolated private static let preparation = "6"
    nonisolated static let version: String = {
        SHA256.hash(data: Data((script + preparation).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }()

    /// Copies a clean raw extension directory into a derived staging folder and prepares it without mutating source files.
    nonisolated static func prepareStagedCopy(from sourceFolder: URL, into preparedFolder: URL, forceRefresh: Bool = false) throws {
        let fm = FileManager.default
        let stampURL = preparedFolder.appendingPathComponent(stamp)
        let manifestURL = preparedFolder.appendingPathComponent("manifest.json")
        if !forceRefresh,
           fm.fileExists(atPath: manifestURL.path),
           (try? String(contentsOf: stampURL, encoding: .utf8)) == version {
            return
        }

        try fm.createDirectory(at: preparedFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: preparedFolder.path) {
            try fm.removeItem(at: preparedFolder)
        }
        try fm.copyItem(at: sourceFolder, to: preparedFolder)
        try prepare(preparedFolder, fresh: true)
    }

    /// Injects Dino's shim script into a prepared extension copy.
    nonisolated static func prepare(_ folder: URL, fresh: Bool = false) throws {
        let files = FileManager.default
        let stampURL = folder.appendingPathComponent(stamp)
        if fresh {
            try? files.removeItem(at: stampURL)
        } else if (try? String(contentsOf: stampURL, encoding: .utf8)) == version {
            return
        }

        let manifestURL = folder.appendingPathComponent("manifest.json")
        guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
            return
        }

        try script.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)

        var permissions = manifest["permissions"] as? [Any] ?? []
        let asked = Set(permissions.compactMap { $0 as? String })
        if !asked.contains("nativeMessaging") {
            permissions.append("nativeMessaging")
        }
        manifest["permissions"] = permissions

        if var background = manifest["background"] as? [String: Any] {
            if let worker = background["service_worker"] as? String { unlink(worker, in: folder) }
            if let worker = background["service_worker"] as? String,
               let path = inside(worker, of: folder),
               var source = try? String(contentsOf: path, encoding: .utf8) {
                if source.hasPrefix(marker), let end = source.range(of: ender) {
                    source = String(source[end.upperBound...]).trimmingPrefix("\n").description
                }
                let first = "import \"/\(file)\";\n"
                while source.hasPrefix(first) { source.removeFirst(first.count) }
                let module = (background["type"] as? String) == "module"
                try (module ? first + source : marker + "\n" + script + "\n" + ender + "\n" + source).write(to: path, atomically: true, encoding: .utf8)
            }
            if var scripts = background["scripts"] as? [String] {
                if scripts.first != file { scripts.insert(file, at: 0) }
                background["scripts"] = scripts
            }
            manifest["background"] = background
        }

        if let entries = manifest["content_scripts"] as? [[String: Any]] {
            manifest["content_scripts"] = entries.map { entry -> [String: Any] in
                var entry = entry
                let world = (entry["world"] as? String)?.uppercased()
                if world != "MAIN", var js = entry["js"] as? [String] {
                    if !js.contains(file) { js.insert(file, at: 0) }
                    entry["js"] = js
                }
                return entry
            }
        }

        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: manifestURL, options: .atomic)

        // Inject shim tag inside HTML documents while preserving leading DOCTYPE for standards mode.
        let walker = files.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let url = walker?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                  ["html", "htm"].contains(url.pathExtension.lowercased()),
                  var html = try? String(contentsOf: url, encoding: .utf8),
                  !html.contains(file)
            else { continue }
            let tag = "<script src=\"/\(file)\"></script>"
            injectScriptTag(tag, into: &html)
            try html.write(to: url, atomically: true, encoding: .utf8)
        }

        try version.write(to: stampURL, atomically: true, encoding: .utf8)
    }

    nonisolated static func injectScriptTag(_ tag: String, into html: inout String) {
        for pattern in ["<head[^>]*>", "<body[^>]*>", "<html[^>]*>", "<!DOCTYPE[^>]*>"] {
            if let anchor = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                html.insert(contentsOf: tag, at: anchor.upperBound)
                return
            }
        }
        html = tag + html
    }

    nonisolated private static func unlink(_ name: String, in folder: URL) {
        let path = folder.appendingPathComponent(name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).standardizedFileURL
        guard path.path.hasPrefix(folder.standardizedFileURL.path + "/"),
              (try? path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        else { return }
        let root = folder.resolvingSymlinksInPath().path
        let parent = path.deletingLastPathComponent().resolvingSymlinksInPath().path
        let target = path.resolvingSymlinksInPath()
        guard parent == root || parent.hasPrefix(root + "/"),
              target.path.hasPrefix(root + "/"),
              (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? Data(contentsOf: target)
        else { return }
        try? FileManager.default.removeItem(at: path)
        try? data.write(to: path)
    }

    nonisolated private static func inside(_ name: String, of folder: URL) -> URL? {
        let path = folder.appendingPathComponent(name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).standardizedFileURL
        guard path.path.hasPrefix(folder.standardizedFileURL.path + "/"),
              (try? path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              path.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/")
        else { return nil }
        return path
    }

    nonisolated static var script: String {
        ScriptLoader.load(named: "extension-shims")
    }

    // MARK: - Answering Native Messages

    static var panelPath: [String: String] = [:]
    static var panelOnClick: Set<String> = []
    static var popups: [String: String] = [:]
    static var sessionStorage: [String: [String: Any]] = [:]
    static let sessionQuotaBytes = 10 * 1024 * 1024

    static func purgeState(for id: String) {
        panelPath.removeValue(forKey: id)
        panelOnClick.remove(id)
        popups.removeValue(forKey: id)
        sessionStorage.removeValue(forKey: id)
    }

    static func answer(_ message: Any, from context: WKWebExtensionContext, manager: ExtensionManager) async throws -> Any? {
        guard let body = message as? [String: Any], let api = body["api"] as? String else {
            return ["value": NSNull()]
        }
        let args = body["args"] as? [Any] ?? []
        do {
            return ["value": try await run(api, args, context: context, manager: manager) ?? NSNull()]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    struct Unsupported: LocalizedError {
        let what: String
        var errorDescription: String? { what }
    }

    static func page(_ path: String, in context: WKWebExtensionContext) -> URL? {
        let base = context.baseURL
        guard let url = URL(string: path.trimmingCharacters(in: CharacterSet(charactersIn: "/")), relativeTo: base)?.absoluteURL,
              url.scheme == base.scheme, url.host == base.host
        else { return nil }
        return url
    }

    static func defaultPanel(_ context: WKWebExtensionContext) -> String? {
        let manifest = context.webExtension.manifest
        let panel = manifest["side_panel"] as? [String: Any]
        return panel?["default_path"] as? String
    }

    static func openPanel(_ context: WKWebExtensionContext, manager: ExtensionManager) {
        guard let path = panelPath[context.uniqueIdentifier] ?? defaultPanel(context) else { return }
        guard let url = ExtensionShims.page(path, in: context) else { return }
        manager.store?.newTab(url: url, configuration: context.webViewConfiguration, select: true)
    }

    private static func run(_ api: String, _ args: [Any], context: WKWebExtensionContext, manager: ExtensionManager) async throws -> Any? {
        let first = args.first
        let id = context.uniqueIdentifier

        switch api {
        case "debug.error":
            let msg = first as? String ?? "?"
            NSLog("[Dino Extension Error - %@]: %@", id, msg)
            return nil

        case "runtime.getPlatformInfo":
            return ["os": "mac", "arch": "arm", "nacl_arch": "arm"]

        // MARK: side panel
        case "sidePanel.setOptions":
            if let path = (first as? [String: Any])?["path"] as? String { panelPath[id] = path }
            return nil
        case "sidePanel.getOptions":
            return ["enabled": true, "path": panelPath[id] ?? defaultPanel(context) ?? ""]
        case "sidePanel.setPanelBehavior":
            if let on = (first as? [String: Any])?["openPanelOnActionClick"] as? Bool {
                if on { panelOnClick.insert(id) } else { panelOnClick.remove(id) }
            }
            return nil
        case "sidePanel.getPanelBehavior":
            return ["openPanelOnActionClick": panelOnClick.contains(id)]
        case "sidePanel.open":
            openPanel(context, manager: manager)
            return nil

        // MARK: offscreen documents
        case "offscreen.createDocument":
            guard let path = (first as? [String: Any])?["url"] as? String else {
                throw Unsupported(what: "No page for the offscreen document")
            }
            let reasons = (first as? [String: Any])?["reasons"] as? [String] ?? []
            try await ExtensionOffscreen.create(path, reasons: reasons, for: context)
            return nil
        case "offscreen.closeDocument":
            ExtensionOffscreen.close(for: id)
            return nil
        case "offscreen.hasDocument":
            return ExtensionOffscreen.hasDocument(for: id)
        case "offscreen.sendMessage":
            guard args.count == 3, let token = first as? String,
                  let sender = args[2] as? [String: Any] else { return ["handled": false] }
            return try await ExtensionOffscreen.send(args[1], sender: sender, token: token, for: id)

        // MARK: contexts & clients
        case "runtime.getContexts":
            let filter = first as? [String: Any] ?? [:]
            let types = filter["contextTypes"] as? [String]
            let urls = filter["documentUrls"] as? [String]
            var found: [[String: Any]] = []
            func add(_ type: String, _ url: URL?) {
                guard types == nil || types!.contains(type) else { return }
                let address = url?.absoluteString ?? ""
                guard urls == nil || urls!.contains(address) else { return }
                found.append([
                    "contextType": type, "contextId": "\(id)-\(type)", "tabId": -1, "windowId": -1,
                    "frameId": type == "BACKGROUND" ? -1 : 0, "documentUrl": address,
                    "documentOrigin": url.map { "\($0.scheme ?? "")://\($0.host ?? "")" } ?? "",
                    "incognito": false
                ])
            }
            if context.webExtension.hasBackgroundContent {
                let manifest = context.webExtension.manifest["background"] as? [String: Any] ?? [:]
                let script = manifest["service_worker"] as? String ?? manifest["page"] as? String
                add("BACKGROUND", script.map { context.baseURL.appendingPathComponent($0) })
            }
            if ExtensionPopup.shared.extensionID == id { add("POPUP", ExtensionPopup.shared.view?.url) }
            for pop in manager.popupWindows where pop.extensionID == id {
                add("POPUP", pop.webView.url)
            }
            for store in AppWindowCoordinator.shared.allStores {
                for tab in store.tabs where !tab.isIncognito && !tab.isGhost {
                    if let url = tab.webView.url, url.host == id {
                        add("TAB", url)
                    }
                }
            }
            found += ExtensionOffscreen.contexts(for: id, matching: filter)
            return found

        case "clients.pages":
            var pages: [[String: Any]] = []
            if let popup = ExtensionPopup.shared.client(of: id) { pages.append(popup) }
            for pop in manager.popupWindows where pop.extensionID == id {
                if let record = pop.clientRecord() { pages.append(record) }
            }
            for store in AppWindowCoordinator.shared.allStores {
                for tab in store.tabs where !tab.isIncognito && !tab.isGhost {
                    guard let url = tab.webView.url, url.host == id else { continue }
                    let shown = (store === AppWindowCoordinator.shared.activeStore) && (tab.id == store.activeTabId)
                    pages.append(["id": tab.id.uuidString, "url": url.absoluteString, "visible": shown, "focused": shown])
                }
            }
            if let url = ExtensionOffscreen.url(for: id) {
                pages.append(["id": "offscreen", "url": url.absoluteString, "visible": false, "focused": false])
            }
            return pages

        case "storage.session.get":
            let storeMap = sessionStorage[id] ?? [:]
            if let single = first as? String {
                if let v = storeMap[single] { return [single: v] }
                return [String: Any]()
            } else if let list = first as? [String] {
                var out: [String: Any] = [:]
                for k in list {
                    if let v = storeMap[k] { out[k] = v }
                }
                return out
            } else if let defaults = first as? [String: Any] {
                var out = defaults
                for (k, _) in defaults {
                    if let v = storeMap[k] { out[k] = v }
                }
                return out
            } else {
                return storeMap
            }

        case "storage.session.set":
            guard let items = first as? [String: Any] else { return [String: Any]() }
            var current = sessionStorage[id] ?? [:]
            var changes: [String: [String: Any]] = [:]
            var candidate = current
            for (k, v) in items {
                candidate[k] = v
            }
            if let encoded = try? JSONSerialization.data(withJSONObject: candidate),
               encoded.count > sessionQuotaBytes {
                throw Unsupported(what: "QUOTA_BYTES quota exceeded for chrome.storage.session")
            }
            for (k, v) in items {
                var change: [String: Any] = ["newValue": v]
                if let oldVal = current[k] {
                    change["oldValue"] = oldVal
                }
                changes[k] = change
                current[k] = v
            }
            sessionStorage[id] = current
            return changes

        case "storage.session.remove":
            let keys: [String] = (first as? String).map { [$0] } ?? (first as? [String]) ?? []
            var current = sessionStorage[id] ?? [:]
            var changes: [String: [String: Any]] = [:]
            for k in keys {
                if let oldVal = current.removeValue(forKey: k) {
                    changes[k] = ["oldValue": oldVal]
                }
            }
            sessionStorage[id] = current
            return changes

        case "storage.session.clear":
            let old = sessionStorage.removeValue(forKey: id) ?? [:]
            var changes: [String: [String: Any]] = [:]
            for (k, v) in old {
                changes[k] = ["oldValue": v]
            }
            return changes

        case "storage.session.getBytesInUse":
            let storeMap = sessionStorage[id] ?? [:]
            let subset: [String: Any]
            if let single = first as? String {
                subset = storeMap[single].map { [single: $0] } ?? [:]
            } else if let keys = first as? [String] {
                var dict: [String: Any] = [:]
                for k in keys {
                    if let v = storeMap[k] { dict[k] = v }
                }
                subset = dict
            } else {
                subset = storeMap
            }
            guard !subset.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: subset) else { return 0 }
            return data.count

        // MARK: fonts & management
        case "fontSettings.getFontList":
            return NSFontManager.shared.availableFontFamilies.map { ["fontId": $0, "displayName": $0] }
        case "fontSettings.getFont":
            return ["fontId": "", "levelOfControl": "not_controllable"]
        case "fontSettings.getDefaultFontSize":
            return ["pixelSize": 16, "levelOfControl": "not_controllable"]
        case "fontSettings.getDefaultFixedFontSize":
            return ["pixelSize": 13, "levelOfControl": "not_controllable"]
        case "fontSettings.getMinimumFontSize":
            return ["pixelSize": 0, "levelOfControl": "not_controllable"]

        case "management.getSelf", "management.get":
            let found = context.webExtension
            return [
                "id": id,
                "name": found.displayName ?? "",
                "shortName": found.displayShortName ?? "",
                "version": found.version ?? "",
                "description": found.displayDescription ?? "",
                "enabled": true,
                "type": "extension",
                "installType": "normal",
                "mayDisable": true,
                "offlineEnabled": true,
                "isApp": false,
                "hostPermissions": [],
                "permissions": []
            ]
        case "management.getAll":
            return []

        // MARK: language & notifications
        case "i18n.detectLanguage":
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(first as? String ?? "")
            let guesses = recognizer.languageHypotheses(withMaximum: 3)
            return [
                "isReliable": (guesses.values.max() ?? 0) > 0.6,
                "languages": guesses.sorted { $0.value > $1.value }.map { ["language": $0.key.rawValue, "percentage": Int($0.value * 100)] }
            ]

        case "notifications.create":
            let named = first as? String
            let options = (named == nil ? first : (args.count > 1 ? args[1] : nil)) as? [String: Any] ?? [:]
            let key = named ?? UUID().uuidString
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            let content = UNMutableNotificationContent()
            content.title = options["title"] as? String ?? (context.webExtension.displayName ?? "")
            content.body = options["message"] as? String ?? ""
            content.subtitle = context.webExtension.displayName ?? ""
            try? await center.add(UNNotificationRequest(identifier: "\(id).\(key)", content: content, trigger: nil))
            return key
        case "notifications.clear":
            if let key = first as? String {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["\(id).\(key)"])
            }
            return true
        case "notifications.getAll":
            return [String: Any]()
        case "notifications.getPermissionLevel":
            return "granted"
        case "notifications.update":
            return false

        // MARK: action popup
        case "action.popup":
            let path = (first as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if path.isEmpty {
                popups.removeValue(forKey: id)
            } else {
                popups[id] = path
            }
            return nil

        // MARK: permissions (returns [String] and prompts on optional shim permissions)
        case "permissions.granted":
            return Array(manager.approvedShimPermissions(for: id)).sorted()
        case "permissions.request":
            let requested = (first as? [String]) ?? []
            return await manager.requestShimPermissions(requested, for: context)
        case "permissions.remove":
            let removing = (first as? [String]) ?? []
            manager.removeShimPermissions(removing, for: id)
            return true

        // MARK: identity
        case "identity.launchWebAuthFlow":
            if let options = first as? [String: Any],
               let urlString = options["url"] as? String,
               let url = URL(string: urlString),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                manager.store?.newTab(url: url, select: true)
            }
            return nil
        case "identity.getProfileUserInfo":
            return ["email": "", "id": ""]
        case "identity.removeCachedAuthToken", "identity.clearAllCachedAuthTokens", "identity.getAuthToken":
            return nil

        // MARK: system
        case "system.cpu.getInfo":
            return [
                "numOfProcessors": ProcessInfo.processInfo.processorCount,
                "archName": "arm64",
                "modelName": "Apple Silicon",
                "features": [],
                "processors": []
            ]
        case "system.memory.getInfo":
            return [
                "capacity": Double(ProcessInfo.processInfo.physicalMemory),
                "availableCapacity": Double(ProcessInfo.processInfo.physicalMemory / 2)
            ]
        case "system.storage.getInfo":
            return []
        case "system.display.getInfo":
            if let screen = NSScreen.main {
                let f = screen.frame
                return [[
                    "id": "screen-main",
                    "name": "Main Display",
                    "isPrimary": true,
                    "bounds": ["left": 0, "top": 0, "width": Int(f.width), "height": Int(f.height)],
                    "workArea": ["left": 0, "top": 0, "width": Int(f.width), "height": Int(f.height)]
                ]]
            }
            return []

        // MARK: bookmarks & history
        case "bookmarks.getTree":
            let nodes = SettingsStore.shared.bookmarks.enumerated().map { idx, bm in
                ["id": bm.id.uuidString, "index": idx, "title": bm.title, "url": bm.url] as [String: Any]
            }
            return [["id": "0", "title": "", "children": [["id": "1", "parentId": "0", "title": "Bookmarks", "children": nodes]]]]
        case "bookmarks.search":
            let q = ((first as? String) ?? ((first as? [String: Any])?["query"] as? String) ?? "").lowercased()
            return SettingsStore.shared.bookmarks.enumerated().compactMap { idx, bm -> [String: Any]? in
                guard q.isEmpty || bm.title.lowercased().contains(q) || bm.url.lowercased().contains(q) else { return nil }
                return ["id": bm.id.uuidString, "index": idx, "title": bm.title, "url": bm.url]
            }
        case _ where api.hasPrefix("bookmarks."):
            return []
        case "history.search":
            let queryObj = first as? [String: Any] ?? [:]
            let q = (queryObj["text"] as? String ?? "").lowercased()
            let maxResults = max(1, min((queryObj["maxResults"] as? Int) ?? 100, 500))
            return HistoryStore.shared.items.filter { item in
                q.isEmpty || item.title.lowercased().contains(q) || item.url.lowercased().contains(q)
            }.prefix(maxResults).map { item in
                [
                    "id": item.id.uuidString,
                    "url": item.url,
                    "title": item.title,
                    "lastVisitTime": item.timestamp.timeIntervalSince1970 * 1000.0,
                    "visitCount": 1
                ] as [String: Any]
            }
        case _ where api.hasPrefix("history."):
            return []

        // MARK: downloads
        case "downloads.search":
            let filter = (first as? [String: Any]) ?? [:]
            let filterId = filter["id"] as? Int
            return DownloadManager.shared.downloads.compactMap { dl -> [String: Any]? in
                let dlId = abs(dl.id.hashValue)
                if let filterId, dlId != filterId { return nil }
                let exists = dl.destinationURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                return [
                    "id": dlId,
                    "url": dl.originalURL.absoluteString,
                    "filename": dl.destinationURL?.path ?? dl.suggestedFilename,
                    "bytesReceived": dl.receivedBytes,
                    "totalBytes": dl.totalBytes,
                    "exists": exists,
                    "state": dl.state == .completed ? "complete" : (dl.state == .failed || dl.state == .cancelled ? "interrupted" : "in_progress")
                ]
            }
        case "downloads.download":
            guard let opts = first as? [String: Any],
                  let rawURL = opts["url"] as? String,
                  let targetURL = URL(string: rawURL),
                  let scheme = targetURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" || scheme == "data" else {
                throw Unsupported(what: "downloads.download requires an http, https, or data URL.")
            }
            guard let webView = manager.store?.activeTab?.webView else {
                throw Unsupported(what: "No active browser tab available to initiate download.")
            }
            let wkDownload = await webView.startDownload(using: URLRequest(url: targetURL))
            let filenameHint = (opts["filename"] as? String) ?? targetURL.lastPathComponent
            DownloadManager.shared.register(wkDownload, from: targetURL, suggestedFilename: filenameHint)
            if let created = DownloadManager.shared.downloads.first {
                return abs(created.id.hashValue)
            }
            throw Unsupported(what: "Failed to register download.")
        case _ where api.hasPrefix("downloads."):
            return nil

        default:
            NSLog("[Dino Extension Shim] Unhandled API: %@", api)
            return nil
        }
    }
}
