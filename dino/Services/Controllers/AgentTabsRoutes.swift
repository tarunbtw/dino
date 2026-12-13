//
//  AgentTabsRoutes.swift
//  dino
//
//  Created by tarun on 12/10/26.
//

import Foundation
import Network
import WebKit

extension DinoAgentServer {
    func handleTabsRoute(method: String, cleanPath: String, bodyData: Data?, queryItem: ((String) -> String?)? = nil, connection: DinoConnection, origin: String?) async -> Bool {
        guard let store = self.store else { return false }

        let segments = cleanPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let isTabPrefix = segments.first == "tabs" || segments.first == "tab"

        func extractTargetTabId(json: [String: Any]?) -> String? {
            var pathTabId: String? = nil
            if isTabPrefix && segments.count >= 2 {
                let seg1 = segments[1]
                let reserved: Set<String> = ["new", "switch", "close", "tier", "split", "promote", "pip", "kill", "reap"]
                if !reserved.contains(seg1.lowercased()) {
                    pathTabId = seg1
                }
            }
            return extractTabId(queryItem: { queryItem?($0) }, bodyJSON: json, pathTabId: pathTabId)
        }

        func resolveOptionalTab(_ explicitId: String?, fallback: () -> Tab?) -> Tab? {
            if let explicitId, !explicitId.isEmpty {
                return self.resolveTab(id: explicitId)
            }
            return fallback()
        }

        switch (method, cleanPath) {
        case ("GET", "/windows"):
            let coordinator = AppWindowCoordinator.shared
            let activeId = coordinator.activeWindowId
            let list: [[String: Any]] = coordinator.allStores.map { winStore in
                [
                    "windowId": winStore.windowId.uuidString,
                    "active": winStore.windowId == activeId,
                    "tabCount": winStore.tabs.count,
                    "activeTabId": winStore.activeTabId?.uuidString ?? "",
                    "activeURL": (winStore.activeTab?.webViewIfLoaded?.url?.absoluteString ?? winStore.activeTab?.url?.absoluteString) ?? ""
                ]
            }
            sendJSON(connection: connection, object: [
                "success": true,
                "windows": list,
                "count": list.count,
                "activeWindowId": activeId?.uuidString ?? ""
            ], origin: origin)
            return true

        case ("POST", "/windows/new"):
            if DinoHeadlessManager.isHeadless {
                sendError(connection: connection, status: "501 Not Implemented", code: "HEADLESS_MULTIWINDOW_UNSUPPORTED", message: "Multi-window creation requires GUI mode; use tabs in headless workers.", origin: origin)
                return true
            }
            let newId = AppWindowCoordinator.shared.requestNewWindow()
            sendJSON(connection: connection, object: [
                "success": true,
                "windowId": newId.uuidString
            ], origin: origin)
            return true

        case ("POST", "/windows/focus"):
            let json = bodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            guard let idStr = (json?["windowId"] as? String) ?? queryItem?("windowId"),
                  let uuid = UUID(uuidString: idStr),
                  AppWindowCoordinator.shared.focusWindow(id: uuid) else {
                sendError(connection: connection, status: "404 Not Found", code: "WINDOW_NOT_FOUND", message: "Window not found", origin: origin)
                return true
            }
            sendJSON(connection: connection, object: ["success": true, "windowId": uuid.uuidString], origin: origin)
            return true

        case ("POST", "/windows/close"):
            if DinoHeadlessManager.isHeadless {
                sendError(connection: connection, status: "501 Not Implemented", code: "HEADLESS_SINGLE_WINDOW", message: "Headless workers host a single offscreen window; use 'dino stop' or close tabs instead.", origin: origin)
                return true
            }
            let json = bodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let rawId = ((json?["windowId"] as? String) ?? queryItem?("windowId"))?.trimmingCharacters(in: .whitespacesAndNewlines)
            let uuid: UUID?
            if let rawId, !rawId.isEmpty {
                uuid = UUID(uuidString: rawId)
            } else {
                uuid = AppWindowCoordinator.shared.activeWindowId
            }
            guard let uuid, AppWindowCoordinator.shared.closeWindow(id: uuid) else {
                sendError(connection: connection, status: "404 Not Found", code: "WINDOW_NOT_FOUND", message: "Window not found", origin: origin)
                return true
            }
            sendJSON(connection: connection, object: ["success": true, "closedWindowId": uuid.uuidString], origin: origin)
            return true

        case ("GET", "/tabs"), ("GET", "/tab"):
            let hotCount = store.tabs.filter { $0.tier == .hot }.count
            let warmCount = store.tabs.filter { $0.tier == .warm }.count
            let coldCount = store.tabs.filter { $0.tier == .cold }.count
            let tabsList: [[String: Any]] = store.tabs.map { tab -> [String: Any] in
                let rawTitle = (tab.webViewIfLoaded?.title?.isEmpty == false ? tab.webViewIfLoaded?.title : tab.title) ?? ""
                let title = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: rawTitle))
                let rawUrlStr = (tab.webViewIfLoaded?.url?.absoluteString ?? tab.url?.absoluteString) ?? ""
                let urlStr = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: rawUrlStr))
                let isActive = tab.id == store.activeTabId
                return [
                    "id": tab.id.uuidString,
                    "title": title,
                    "url": urlStr,
                    "openerTabId": (tab.openerTabId?.uuidString as Any?) ?? NSNull(),
                    "isIncognito": tab.isIncognito,
                    "isGhost": tab.isGhost,
                    "active": isActive,
                    "isActive": isActive,
                    "isLoading": tab.isLoading,
                    "tier": tab.tier.rawValue,
                    "tabVirtualization": [
                        "tier": tab.tier.rawValue,
                        "isSuspended": tab.tier == .cold,
                        "lastActive": tab.lastActiveTime.timeIntervalSince1970 * 1000.0
                    ]
                ]
            }
            sendJSON(connection: connection, object: [
                "tabs": tabsList,
                "tabsCount": store.tabs.count,
                "tabCount": store.tabs.count,
                "ghostTabsCount": store.ghostTabs.count,
                "tabVirtualization": [
                    "hot": hotCount,
                    "warm": warmCount,
                    "cold": coldCount,
                    "supportedTiers": ["hot", "warm", "cold"]
                ]
            ], origin: origin)
            return true

        case ("POST", "/tabs/new"), ("POST", "/tab/new"):
            var targetURL: URL? = nil
            var select = true
            var isIncognito = false
            var isGhost = false

            var allowLocal = false
            if let bodyData = bodyData,
               let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] {
                if let urlStr = json["url"] as? String, let parsed = URL(string: urlStr) {
                    targetURL = parsed
                }
                if let local = json["allowLocalFiles"] as? Bool { allowLocal = local }
                if let sel = json["select"] as? Bool { select = sel }
                if let inc = json["isIncognito"] as? Bool { isIncognito = inc }
                if let gh = json["isGhost"] as? Bool { isGhost = gh } else if let gh = json["ghost"] as? Bool { isGhost = gh }
                if isGhost && json["select"] == nil { select = false }
            }
            if let url = targetURL,
               let violation = DinoAgentServer.shared.validateNavigationURL(url, allowLocalFiles: allowLocal) {
                sendError(connection: connection, status: violation.status, code: violation.code, message: violation.message, origin: origin)
                return true
            }

            let newTab = store.newTab(url: targetURL, isIncognito: isIncognito, isGhost: isGhost, select: select)
            DinoCDPSessionManager.shared.notifyTargetCreated(tab: newTab, serverPort: self.port)
            if targetURL != nil {
                // ponytail: Deterministically await initial navigation settle so agents can immediately
                // snapshot or evaluate scripts without triggering NAVIGATION_BUSY race conditions.
                _ = await newTab.driver.waitForNavigationSettled(timeout: 8.0)
            }
            let rawNewTitle = (newTab.webViewIfLoaded?.title?.isEmpty == false ? newTab.webViewIfLoaded?.title : newTab.title) ?? ""
            let newTitle = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: rawNewTitle))
            let newURL = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: (newTab.webViewIfLoaded?.url?.absoluteString ?? newTab.url?.absoluteString) ?? ""))
            sendJSON(connection: connection, object: [
                "success": true,
                "tabId": newTab.id.uuidString,
                "title": newTitle,
                "url": newURL,
                "isGhost": newTab.isGhost,
                "tabsCount": store.tabs.count,
                "tabCount": store.tabs.count,
                "ghostTabsCount": store.ghostTabs.count
            ], origin: origin)
            return true

        case ("POST", "/tabs/switch"), ("POST", "/tab/switch"):
            var json: [String: Any]? = nil
            if let bodyData = bodyData {
                json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            }
            guard let targetId = extractTargetTabId(json: json),
                  let tab = self.resolveTab(id: targetId) else {
                sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "Tab not found: \(extractTargetTabId(json: json) ?? "unknown")", origin: origin)
                return true
            }
            store.selectTab(id: tab.id)
            sendJSON(connection: connection, object: ["success": true, "activeTabId": tab.id.uuidString, "tabsCount": store.tabs.count, "tabCount": store.tabs.count], origin: origin)
            return true

        case ("POST", "/tabs/close"), ("DELETE", "/tabs/close"), ("DELETE", "/tabs"), ("DELETE", "/tab"), ("POST", "/tab/close"):
            var json: [String: Any]? = nil
            if let bodyData = bodyData {
                json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            }
            let targetTab: Tab?
            if let targetId = extractTargetTabId(json: json) {
                targetTab = self.resolveTab(id: targetId, hydrateIfCold: false)
            } else {
                targetTab = store.activeTab
            }
            guard let tab = targetTab else {
                sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "Tab not found", origin: origin)
                return true
            }
            let closedId = tab.id.uuidString
            store.closeTab(id: tab.id)
            DinoCDPSessionManager.shared.notifyTargetDestroyed(tabId: closedId)
            sendJSON(connection: connection, object: ["success": true, "closedTabId": closedId, "tabsCount": store.tabs.count, "tabCount": store.tabs.count], origin: origin)
            return true

        case ("POST", "/tabs/tier"):
            var json: [String: Any]? = nil
            if let bodyData = bodyData {
                json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            }
            let targetTabId = extractTargetTabId(json: json)
            guard let tab = requireTab(id: targetTabId, hydrateIfCold: false, connection: connection, origin: origin) else {
                return true
            }
            guard let tierStr = (json?["tier"] as? String) ?? queryItem?("tier"),
                  let newTier = TabTier(rawValue: tierStr.lowercased()) else {
                sendError(connection: connection, status: "400 Bad Request", code: "INVALID_PAYLOAD", message: "Missing or invalid 'tier' (expected 'hot', 'warm', or 'cold')", origin: origin)
                return true
            }
            applyTier(newTier, to: tab, store: store, connection: connection, origin: origin)
            return true

        case ("POST", "/tabs/split"):
            var json: [String: Any]? = nil
            if let bodyData = bodyData {
                json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            }
            let targetTabId = extractTargetTabId(json: json)
            let targetTab = resolveOptionalTab(targetTabId) { store.ghostTabs.first }
            guard let tab = targetTab else {
                sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "No tab found to split: \(targetTabId ?? "unknown")", origin: origin)
                return true
            }
            let ratio = (json?["ratio"] as? Double) ?? 0.5
            store.splitGhostTab(id: tab.id, ratio: ratio)
            sendJSON(connection: connection, object: [
                "success": true,
                "splitTabId": tab.id.uuidString,
                "activeTabId": store.activeTabId?.uuidString ?? "",
                "isSplitActive": store.activeSplitPair != nil
            ], origin: origin)
            return true

        case ("POST", "/tabs/promote"):
            var json: [String: Any]? = nil
            if let bodyData = bodyData {
                json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            }
            let targetTabId = extractTargetTabId(json: json)
            let targetTab = resolveOptionalTab(targetTabId) { store.ghostTabs.first }
            guard let tab = targetTab else {
                sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "No ghost tab found to promote: \(targetTabId ?? "unknown")", origin: origin)
                return true
            }
            store.promoteGhostTab(id: tab.id)
            sendJSON(connection: connection, object: [
                "success": true,
                "tabId": tab.id.uuidString,
                "isGhost": false,
                "tabsCount": store.tabs.count,
                "ghostTabsCount": store.ghostTabs.count
            ], origin: origin)
            return true

        case ("POST", "/tabs/pip"), ("POST", "/agent/pip"):
            var json: [String: Any]? = nil
            if let bodyData = bodyData {
                json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            }
            let actionStr = (json?["action"] as? String)?.lowercased() ?? "toggle"
            if actionStr == "dismiss" || actionStr == "close" {
                AgentPiPManager.shared.dismiss()
                sendJSON(connection: connection, object: ["success": true, "isFloating": false], origin: origin)
                return true
            }
            let targetTabId = extractTargetTabId(json: json)
            let targetTab = resolveOptionalTab(targetTabId) { store.ghostTabs.first ?? store.activeTab }
            guard let tab = targetTab else {
                sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "No tab found for PiP: \(targetTabId ?? "unknown")", origin: origin)
                return true
            }
            if actionStr == "present" {
                AgentPiPManager.shared.present(tab: tab, store: store)
            } else {
                AgentPiPManager.shared.toggle(tab: tab, store: store)
            }
            sendJSON(connection: connection, object: [
                "success": true,
                "tabId": tab.id.uuidString,
                "isFloating": AgentPiPManager.shared.isFloating
            ], origin: origin)
            return true

        case ("GET", "/extensions"):
            let exts: [[String: Any]] = ExtensionManager.shared.installed.map { ext in
                var dict: [String: Any] = [
                    "id": ext.id,
                    "name": ext.name,
                    "version": ext.version,
                    "enabled": ext.enabled,
                    "fromStore": ext.fromStore,
                    "pinned": ext.pinned,
                    "permissions": ext.permissions
                ]
                if let p = ext.popupPath { dict["popupPath"] = p }
                if let o = ext.optionsPath { dict["optionsPath"] = o }
                return dict
            }
            sendJSON(connection: connection, object: ["extensions": exts, "count": exts.count, "success": true], origin: origin)
            return true

        case ("POST", "/extensions/toggle"):
            guard let bodyData = bodyData,
                  let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
                  let id = json["id"] as? String, !id.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_ID", message: "Missing extension 'id'", origin: origin)
                return true
            }
            let mgr = ExtensionManager.shared
            guard let existing = mgr.installed.first(where: { $0.id == id }) else {
                sendError(connection: connection, status: "404 Not Found", code: "EXTENSION_NOT_FOUND", message: "Extension not found: \(id)", origin: origin)
                return true
            }
            if let reqEnabled = json["enabled"] as? Bool {
                if existing.enabled != reqEnabled {
                    mgr.toggleEnabled(id: id)
                }
            } else {
                mgr.toggleEnabled(id: id)
            }
            let updated = mgr.installed.first(where: { $0.id == id })
            sendJSON(connection: connection, object: ["success": true, "id": id, "enabled": updated?.enabled ?? false], origin: origin)
            return true

        default:
            if isTabPrefix && segments.count == 2 {
                let targetId = segments[1]
                let reserved: Set<String> = ["new", "switch", "close", "tier", "split", "promote", "pip", "kill", "reap"]
                if !reserved.contains(targetId.lowercased()) {
                    guard let tab = self.resolveTab(id: targetId, hydrateIfCold: false) else {
                        sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "Tab not found: \(targetId)", origin: origin)
                        return true
                    }
                    if method == "GET" {
                        let rawTitle = (tab.webViewIfLoaded?.title?.isEmpty == false ? tab.webViewIfLoaded?.title : tab.title) ?? ""
                let title = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: rawTitle))
                        let rawUrlStr = (tab.webViewIfLoaded?.url?.absoluteString ?? tab.url?.absoluteString) ?? ""
                        let urlStr = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: rawUrlStr))
                        let isActive = tab.id == store.activeTabId
                        sendJSON(connection: connection, object: [
                            "success": true,
                            "tab": [
                                "id": tab.id.uuidString,
                                "title": title,
                                "url": urlStr,
                                "isIncognito": tab.isIncognito,
                                "isGhost": tab.isGhost,
                                "active": isActive,
                                "isActive": isActive,
                                "isLoading": tab.isLoading,
                                "tier": tab.tier.rawValue,
                                "tabVirtualization": [
                                    "tier": tab.tier.rawValue,
                                    "isSuspended": tab.tier == .cold,
                                    "lastActive": tab.lastActiveTime.timeIntervalSince1970 * 1000.0
                                ]
                            ]
                        ], origin: origin)
                        return true
                    } else if method == "DELETE" {
                        let closedId = tab.id.uuidString
                        store.closeTab(id: tab.id)
                        DinoCDPSessionManager.shared.notifyTargetDestroyed(tabId: closedId)
                        sendJSON(connection: connection, object: [
                            "success": true,
                            "closedTabId": closedId,
                            "tabsCount": store.tabs.count,
                            "tabCount": store.tabs.count
                        ], origin: origin)
                        return true
                    }
                }
            } else if isTabPrefix && segments.count == 3 {
                let targetId = segments[1]
                let action = segments[2].lowercased()
                guard let tab = self.resolveTab(id: targetId, hydrateIfCold: !(action == "close" || action == "tier")) else {
                    sendError(connection: connection, status: "404 Not Found", code: "TAB_NOT_FOUND", message: "Tab not found: \(targetId)", origin: origin)
                    return true
                }
                if action == "close" && (method == "POST" || method == "DELETE") {
                    let closedId = tab.id.uuidString
                    store.closeTab(id: tab.id)
                    DinoCDPSessionManager.shared.notifyTargetDestroyed(tabId: closedId)
                    sendJSON(connection: connection, object: [
                        "success": true,
                        "closedTabId": closedId,
                        "tabsCount": store.tabs.count,
                        "tabCount": store.tabs.count
                    ], origin: origin)
                    return true
                } else if (action == "switch" || action == "select") && method == "POST" {
                    store.selectTab(id: tab.id)
                    sendJSON(connection: connection, object: [
                        "success": true,
                        "activeTabId": tab.id.uuidString,
                        "tabsCount": store.tabs.count,
                        "tabCount": store.tabs.count
                    ], origin: origin)
                    return true
                } else if action == "tier" && method == "POST" {
                    var json: [String: Any]? = nil
                    if let bodyData = bodyData {
                        json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
                    }
                    guard let tierStr = (json?["tier"] as? String) ?? queryItem?("tier"),
                          let newTier = TabTier(rawValue: tierStr.lowercased()) else {
                        sendError(connection: connection, status: "400 Bad Request", code: "INVALID_PAYLOAD", message: "Missing or invalid 'tier' (expected 'hot', 'warm', or 'cold')", origin: origin)
                        return true
                    }
                    applyTier(newTier, to: tab, store: store, connection: connection, origin: origin)
                    return true
                }
            }
            return false
        }
    }

    private func applyTier(_ newTier: TabTier, to tab: Tab, store: BrowserStore, connection: DinoConnection, origin: String?) {
        if newTier == .cold && tab.id == store.activeTabId {
            sendError(
                connection: connection,
                status: "409 Conflict",
                code: "ACTIVE_TAB_CANNOT_FREEZE",
                message: "Cannot freeze the currently active tab to 'cold'. Switch to another tab first.",
                origin: origin
            )
            return
        }
        switch newTier {
        case .cold:
            if tab.url == nil || tab.isBlank || tab.isInternalPage {
                sendError(
                    connection: connection,
                    status: "409 Conflict",
                    code: "EMPTY_OR_INTERNAL_TAB_CANNOT_FREEZE",
                    message: "Cannot freeze an empty, blank, or internal tab to 'cold'.",
                    origin: origin
                )
                return
            }
            tab.dehydrateToCold(force: true)
        case .hot:
            tab.hydrateToHot()
        case .warm:
            tab.tier = .warm
        }
        sendJSON(connection: connection, object: [
            "success": true,
            "tabId": tab.id.uuidString,
            "tier": tab.tier.rawValue
        ], origin: origin)
    }
}
