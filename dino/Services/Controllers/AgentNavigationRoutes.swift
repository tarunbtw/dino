//
//  AgentNavigationRoutes.swift
//  dino
//
//  Created by tarun on 12/10/26.
//

import Foundation
import Network
import WebKit

extension DinoAgentServer {
    func handleNavAction(_ action: String, tab: Tab, connection: DinoConnection, origin: String?) async {
        switch action {
        case "back":
            if !tab.canGoBack {
                sendError(connection: connection, status: "409 Conflict", code: "CANNOT_GO_BACK", message: "Cannot go back: navigation history is empty", extra: ["action": "back"], origin: origin)
            } else {
                tab.goBack()
                sendJSON(connection: connection, object: ["success": true, "action": "back"], origin: origin)
            }
        case "forward":
            if !tab.canGoForward {
                sendError(connection: connection, status: "409 Conflict", code: "CANNOT_GO_FORWARD", message: "Cannot go forward: navigation history is empty", extra: ["action": "forward"], origin: origin)
            } else {
                tab.goForward()
                sendJSON(connection: connection, object: ["success": true, "action": "forward"], origin: origin)
            }
        case "reload":
            tab.reload()
            _ = await tab.driver.waitForNavigationSettled(timeout: 5.0)
            sendJSON(connection: connection, object: ["success": true, "action": "reload"], origin: origin)
        default:
            break
        }
    }

    func handleNavigationRoute(method: String, cleanPath: String, bodyData: Data?, queryItem: (String) -> String?, connection: DinoConnection, origin: String?) async -> Bool {
        switch (method, cleanPath) {
        case ("POST", "/navigate"):
            guard let bodyData = bodyData, !bodyData.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_BODY", message: "Missing body in /navigate", origin: origin)
                return true
            }
            guard let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] else {
                sendError(connection: connection, status: "400 Bad Request", code: "MALFORMED_JSON", message: "Malformed JSON in request body", origin: origin)
                return true
            }
            let tid = extractTabId(queryItem: queryItem, bodyJSON: json)
            let activeTab: Tab
            if let target = resolveTab(id: tid) {
                activeTab = target
            } else if tid == nil, let store = self.store {
                if let first = store.tabs.first {
                    store.selectTab(id: first.id)
                    activeTab = first
                } else {
                    activeTab = store.newTab(url: nil, select: true)
                }
            } else {
                guard let tab = requireTab(id: tid, connection: connection, origin: origin) else { return true }
                activeTab = tab
            }
            let action = (json["action"] as? String)?.lowercased()
            if let action = action, ["back", "forward", "reload"].contains(action) {
                await handleNavAction(action, tab: activeTab, connection: connection, origin: origin)
            } else {
                guard let urlStr = json["url"] as? String, let url = URL(string: urlStr), url.scheme != nil else {
                    sendError(connection: connection, status: "400 Bad Request", code: "INVALID_URL", message: "Missing or invalid url in body", origin: origin)
                    return true
                }
                let allowLocal = (json["allowLocalFiles"] as? Bool) ?? false
                if let violation = DinoAgentServer.shared.validateNavigationURL(url, allowLocalFiles: allowLocal) {
                    if violation.code == "DOMAIN_NOT_ALLOWED", let host = url.host {
                        sendJSON(connection: connection, status: violation.status, object: [
                            "success": false,
                            "error": violation.message,
                            "code": violation.code,
                            "domain": host,
                            "policyMode": DinoAgentServer.shared.policyMode
                        ], origin: origin)
                    } else {
                        sendError(connection: connection, status: violation.status, code: violation.code, message: violation.message, origin: origin)
                    }
                    return true
                }
                let navTimeoutSecs = min(max(Double((json["timeoutMs"] as? Int) ?? 15000) / 1000.0, 0.5), 30.0)
                let mySeq = activeTab.navigationSeq + 1
                activeTab.load(url: url)
                // Await navigation resolution (commitment or provisional failure)
                var navError: String? = nil
                var superseded = false
                var didComplete = false
                let navStart = Date()
                while Date().timeIntervalSince(navStart) < navTimeoutSecs {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    if activeTab.navigationSeq != mySeq {
                        superseded = true
                        break
                    }
                    if activeTab.lastFailedNavigationSeq == mySeq, let err = activeTab.lastNavigationError {
                        navError = err
                        break
                    }
                    if activeTab.finishedNavigationSeq >= mySeq || (activeTab.committedNavigationSeq >= mySeq && !activeTab.webView.isLoading) {
                        if let pending = activeTab.pendingDialog {
                        sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                        return true
                    }
                    let readyState = (try? await activeTab.webView.evaluateJavaScript("document.readyState")) as? String
                        if readyState == "interactive" || readyState == "complete" || readyState == nil {
                            didComplete = true
                            break
                        }
                    }
                }
                if superseded {
                    DinoRouteCache.shared.record(eventType: "navigationCancelled", message: "Navigation superseded for \(url.absoluteString)", tabId: activeTab.id.uuidString)
                    sendJSON(connection: connection, status: "409 Conflict", object: ["success": false, "cancelled": true, "code": "NAVIGATION_SUPERSEDED", "reason": "superseded", "navigatedTo": url.absoluteString], origin: origin)
                } else if let navError = navError {
                    DinoRouteCache.shared.record(eventType: "navigationError", message: "Navigation failed for \(url.absoluteString): \(navError)", tabId: activeTab.id.uuidString)
                    sendJSON(connection: connection, status: "502 Bad Gateway", object: ["success": false, "error": navError, "code": "NAVIGATION_FAILED", "navigatedTo": url.absoluteString], origin: origin)
                } else if !didComplete {
                    DinoRouteCache.shared.record(eventType: "navigationTimeout", message: "Navigation timed out for \(url.absoluteString)", tabId: activeTab.id.uuidString)
                    sendJSON(connection: connection, status: "408 Request Timeout", object: ["success": false, "timeout": true, "code": "NAVIGATION_TIMEOUT", "error": "Navigation did not finish within \(String(format: "%.1fs", navTimeoutSecs))", "navigatedTo": url.absoluteString], origin: origin)
                } else {
                    var resolvedTitle = activeTab.webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if resolvedTitle.isEmpty && activeTab.title != "New Tab" && !activeTab.title.isEmpty {
                        resolvedTitle = activeTab.title
                    }
                    if resolvedTitle.isEmpty || resolvedTitle == "New Tab" {
                        if let docTitle = (try? await activeTab.webView.evaluateJavaScript("document.title")) as? String,
                           !docTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            resolvedTitle = docTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            activeTab.title = resolvedTitle
                        } else {
                            resolvedTitle = url.host ?? activeTab.title
                        }
                    }
                    resolvedTitle = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: resolvedTitle))
                    let safeNavURL = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: url.absoluteString))
                    DinoRouteCache.shared.record(eventType: "navigation", message: "Navigated to \(safeNavURL)", tabId: activeTab.id.uuidString)
                    sendJSON(connection: connection, status: "200 OK", object: ["success": true, "navigatedTo": safeNavURL, "title": resolvedTitle], origin: origin)
                }
            }
            return true

        case ("POST", "/navigate/back"), ("POST", "/navigate/forward"), ("POST", "/navigate/reload"):
            let bodyJSON = bodyData.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            let tid = extractTabId(queryItem: queryItem, bodyJSON: bodyJSON)
            guard let activeTab = requireTab(id: tid, connection: connection, origin: origin) else { return true }
            if let pending = activeTab.pendingDialog {
                sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                return true
            }
            let navAction = cleanPath.components(separatedBy: "/").last ?? "reload"
            await handleNavAction(navAction, tab: activeTab, connection: connection, origin: origin)
            return true

        case ("POST", "/wait"):
            var mode = "auto"
            var quietMs = 250
            var timeoutMs = 5000
            var durationMs = 1000
            var selector = ""
            var urlPattern = ""
            var textPattern = queryItem("text") ?? ""
            var stateExpected = queryItem("state")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            var idleMs = 500
            var bodyJSON: [String: Any]? = nil

            if let bodyData = bodyData,
               let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] {
                bodyJSON = json
                if let m = json["mode"] as? String { mode = m.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                if let q = json["quietMs"] as? Int { quietMs = min(max(10, q), 60_000) }
                if let t = json["timeoutMs"] as? Int { timeoutMs = t }
                if let d = json["durationMs"] as? Int { durationMs = d }
                if let s = json["selector"] as? String { selector = s }
                if let u = json["urlPattern"] as? String { urlPattern = u }
                if let u = json["url"] as? String, urlPattern.isEmpty { urlPattern = u }
                if let tp = json["text"] as? String { textPattern = tp }
                if let st = json["state"] as? String { stateExpected = st.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                if let i = json["idleMs"] as? Int { idleMs = min(max(50, i), 60_000) }
            }
            timeoutMs = min(max(50, timeoutMs), 300_000)
            durationMs = min(max(0, durationMs), 300_000)
            let tid = extractTabId(queryItem: queryItem, bodyJSON: bodyJSON)
            if !textPattern.isEmpty && (mode == "auto" || mode == "default") { mode = "text" }
            if !stateExpected.isEmpty && (mode == "auto" || mode == "default") { mode = "state" }
            if mode.isEmpty { mode = "auto" }

            guard let activeTab = requireTab(id: tid, connection: connection, origin: origin) else { return true }
            if let pending = activeTab.pendingDialog {
                sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                return true
            }
            let isTabOpen: () -> Bool = { [weak self, weak activeTab] in
                guard let self, let activeTab else { return false }
                return self.store?.tabs.contains(where: { $0.id == activeTab.id }) == true
            }
            @discardableResult
            func abortIfTabClosed() -> Bool {
                guard !isTabOpen() else { return false }
                sendError(connection: connection, status: "410 Gone", code: "TAB_CLOSED", message: "Target tab was closed while waiting", origin: origin)
                return true
            }

            switch mode {
            case "auto", "default":
                let startTime = Date()
                let maxTimeoutSec = Double(timeoutMs) / 1000.0

                // Quick short-circuit: if page is already loaded, not navigating, and quiescent
                if !activeTab.isLoading && selector.isEmpty {
                    let quickState = (try? await activeTab.webView.evaluateJavaScript("document.readyState")) as? String
                    let inflight = (try? await activeTab.webView.evaluateJavaScript("window.__dino_inflight_count || 0")) as? Int ?? 0
                    if (quickState == "complete" || quickState == "interactive") && inflight == 0 {
                        let stabilityResult = try? await activeTab.waitForStability(quietMs: 60, timeoutMs: 250)
                        let response: [String: Any] = [
                            "success": true,
                            "mode": "auto",
                            "message": "Page settled (quiescent)",
                            "mutations": (stabilityResult?["mutations"] as? Int) ?? 0
                        ]
                        sendJSON(connection: connection, object: response, origin: origin)
                        return true
                    }
                }

                // 1. Navigation check: if active page is navigating, wait for it to settle
                if activeTab.isLoading {
                    await activeTab.waitForNavigationSettled(timeout: max(0.5, maxTimeoutSec - Date().timeIntervalSince(startTime)))
                }

                // Ensure document readyState is not 'loading'
                let readyDeadline = Date().addingTimeInterval(min(2.0, max(0.2, maxTimeoutSec - Date().timeIntervalSince(startTime))))
                while Date() < readyDeadline {
                    if let pending = activeTab.pendingDialog {
                        sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                        return true
                    }
                    let readyState = (try? await activeTab.webView.evaluateJavaScript("document.readyState")) as? String
                    if readyState != "loading" { break }
                    try? await Task.sleep(nanoseconds: 40_000_000)
                }

                // 2. Target readiness check (if selector or elementId is passed)
                var targetAppeared = false
                if !selector.isEmpty {
                    let escapedSelector: String
                    if let data = try? JSONEncoder().encode(selector), let str = String(data: data, encoding: .utf8) {
                        escapedSelector = str
                    } else {
                        escapedSelector = "\"\(selector)\""
                    }
                    let checkScript = """
                    (() => {
                        var sel = \(escapedSelector);
                        if (window.__dino && window.__dino.findInTree) {
                            try { if (window.__dino.findInTree(document, sel)) return true; } catch(e) {}
                        }
                        try { if (document.querySelector(sel) || document.querySelector('[data-dino-id="' + sel + '"]')) return true; } catch(e) {}
                        return false;
                    })()
                    """
                    await activeTab.driver.ensureDinoScriptInjected()
                    let selectorDeadline = Date().addingTimeInterval(max(0.1, maxTimeoutSec - Date().timeIntervalSince(startTime)))
                    while Date() < selectorDeadline {
                        let found = (try? await activeTab.driver.evalIsolated(checkScript)) as? Bool ?? false
                        if found {
                            targetAppeared = true
                            break
                        }
                        try? await Task.sleep(nanoseconds: 50_000_000)
                    }
                }

                // 3. Network inflight check: wait for inflight network requests to settle (200ms quiet window, capped at 2.5s)
                let netCap = min(2.5, max(0.2, maxTimeoutSec - Date().timeIntervalSince(startTime)))
                let netDeadline = Date().addingTimeInterval(netCap)
                var netQuietStart = Date()
                while Date() < netDeadline {
                    let inflightCount = (try? await activeTab.webView.evaluateJavaScript("window.__dino_inflight_count || 0")) as? Int ?? 0
                    if inflightCount > 0 {
                        netQuietStart = Date()
                        try? await Task.sleep(nanoseconds: 60_000_000)
                    } else {
                        if Date().timeIntervalSince(netQuietStart) >= 0.2 {
                            break
                        }
                        try? await Task.sleep(nanoseconds: 40_000_000)
                    }
                }

                // 4. DOM stability check: await DOM mutation quiet period
                let remainingSec = max(0.1, maxTimeoutSec - Date().timeIntervalSince(startTime))
                let remainingMs = Int(remainingSec * 1000.0)
                do {
                    let stabilityResult = try await activeTab.waitForStability(quietMs: min(quietMs, 200), timeoutMs: remainingMs)
                    var response: [String: Any] = [
                        "success": true,
                        "mode": "auto",
                        "message": "Page settled (navigation, network, and DOM stable)"
                    ]
                    if !selector.isEmpty {
                        response["selector"] = selector
                        response["targetAppeared"] = targetAppeared
                    }
                    if let mut = stabilityResult["mutations"] as? Int {
                        response["mutations"] = mut
                    }
                    sendJSON(connection: connection, object: response, origin: origin)
                } catch {
                    sendJSON(connection: connection, object: [
                        "success": true,
                        "mode": "auto",
                        "message": "Auto-wait completed with fallback stability: \(error.localizedDescription)"
                    ], origin: origin)
                }

            case "stability", "stable", "domstable", "idle", "quiescence":
                do {
                    let result = try await activeTab.waitForStability(quietMs: quietMs, timeoutMs: timeoutMs)
                    if (result["code"] as? String) == "PENDING_DIALOG", let pending = activeTab.pendingDialog {
                        sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                        return true
                    }
                    let ok = (result["success"] as? Bool) ?? true
                    let status = ok ? "200 OK" : ((result["reason"] as? String) == "timeout" ? "408 Request Timeout" : "422 Unprocessable Content")
                    sendJSON(connection: connection, status: status, object: result, origin: origin)
                } catch {
                    sendError(connection: connection, status: "500 Internal Server Error", code: "WAIT_ERROR", message: error.localizedDescription, origin: origin)
                }

            case "selector":
                guard !selector.isEmpty else {
                    sendError(connection: connection, status: "400 Bad Request", code: "MISSING_SELECTOR", message: "Missing selector string", origin: origin)
                    return true
                }
                let startTime = Date()
                let maxDuration = Double(timeoutMs) / 1000.0

                let escapedSelector: String = (try? String(data: JSONEncoder().encode(selector), encoding: .utf8)) ?? "\"\(selector)\""
                let escapedText: String = textPattern.isEmpty ? "null" : ((try? String(data: JSONEncoder().encode(textPattern), encoding: .utf8)) ?? "\"\(textPattern)\"")
                let escapedState: String = stateExpected.isEmpty ? "null" : ((try? String(data: JSONEncoder().encode(stateExpected), encoding: .utf8)) ?? "\"\(stateExpected)\"")

                let checkScript = """
                (() => {
                    var sel = \(escapedSelector);
                    var targetText = \(escapedText);
                    var expectedState = \(escapedState);
                    function checkElementMatch(el) {
                        if (!el) return false;
                        if (targetText) {
                            var txt = (el.innerText || el.textContent || el.value || '').toLowerCase();
                            if (txt.indexOf(targetText.toLowerCase()) === -1) return false;
                        }
                        if (expectedState) {
                            var style = window.getComputedStyle(el);
                            var isVis = (style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0');
                            if (expectedState === 'visible' && !isVis) return false;
                            if (expectedState === 'hidden' && isVis) return false;
                            if (expectedState === 'enabled' && (el.disabled || el.hasAttribute('disabled'))) return false;
                            if (expectedState === 'disabled' && (!el.disabled && !el.hasAttribute('disabled'))) return false;
                        }
                        return true;
                    }
                    function match(node, s) {
                        if (!node) return false;
                        try {
                            var el = (node.matches && node.matches(s)) ? node : (node.querySelector(s) || node.querySelector('[data-dino-id="' + s + '"]'));
                            if (el && checkElementMatch(el)) return true;
                        } catch(e) {}
                        return false;
                    }
                    function deepSearch(root) {
                        if (!root) return false;
                        if (match(root, sel)) return true;
                        try {
                            var all = root.querySelectorAll('*');
                            for (var i = 0; i < all.length; i++) {
                                var el = all[i];
                                if (el.shadowRoot) {
                                    if (deepSearch(el.shadowRoot)) return true;
                                }
                                if (el.tagName === 'IFRAME') {
                                    try {
                                        var fDoc = el.contentDocument || (el.contentWindow ? el.contentWindow.document : null);
                                        if (fDoc && deepSearch(fDoc)) return true;
                                    } catch(e) {}
                                }
                            }
                        } catch(e) {}
                        return false;
                    }
                    if (window.__dino && window.__dino.findInTree) {
                        try {
                            if (window.__dino.findInTree(document, sel)) return true;
                        } catch(e) {}
                    }
                    return deepSearch(document);
                })()
                """

                await activeTab.driver.ensureDinoScriptInjected()
                var found = false
                while Date().timeIntervalSince(startTime) < maxDuration {
                    if abortIfTabClosed() { return true }
                    if !activeTab.isLoading {
                        let res = (try? await activeTab.driver.evalIsolated(checkScript)) as? Bool ?? false
                        if res {
                            found = true
                            break
                        }
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }

                if found {
                    sendJSON(connection: connection, object: ["success": true, "selector": selector, "message": "Element appeared"], origin: origin)
                } else {
                    sendError(connection: connection, status: "408 Request Timeout", code: "TIMEOUT", message: "Timeout waiting for selector '\(selector)'", extra: ["reason": "timeout"], origin: origin)
                }

            case "networkidle", "network_idle":
                let startTime = Date()
                var lastActivity = Date()
                var prevCount = activeTab.networkEntries.count
                while Date().timeIntervalSince(startTime) < (Double(timeoutMs) / 1000.0) {
                    if abortIfTabClosed() { return true }
                    if let pending = activeTab.pendingDialog {
                        sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                        return true
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    let currentCount = activeTab.networkEntries.count
                    let pageInflight = (try? await activeTab.webView.evaluateJavaScript("window.__dino_inflight_count || 0")) as? Int ?? 0
                    let isolatedInflight = (try? await activeTab.driver.evalIsolated("window.__dino_inflight_count || 0")) as? Int ?? 0
                    let inflight = pageInflight + isolatedInflight
                    if currentCount != prevCount || inflight > 0 || activeTab.isLoading {
                        prevCount = currentCount
                        lastActivity = Date()
                    } else if Date().timeIntervalSince(lastActivity) >= (Double(idleMs) / 1000.0) {
                        sendJSON(connection: connection, object: ["success": true, "message": "Network idle for \(idleMs)ms", "requests": currentCount], origin: origin)
                        return true
                    }
                }
                sendError(connection: connection, status: "408 Request Timeout", code: "TIMEOUT", message: "Exceeded max wait of \(timeoutMs)ms waiting for network idle", extra: ["reason": "timeout"], origin: origin)

            case "navigation", "load", "url":
                let expectedPattern = !urlPattern.isEmpty ? urlPattern : selector
                let regex = !expectedPattern.isEmpty ? try? NSRegularExpression(pattern: expectedPattern, options: .caseInsensitive) : nil
                let initialUrl = activeTab.url?.absoluteString ?? ""
                var didStartNavigating = activeTab.isLoading
                let startTime = Date()

                while Date().timeIntervalSince(startTime) < (Double(timeoutMs) / 1000.0) {
                    if abortIfTabClosed() { return true }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    let curUrl = activeTab.url?.absoluteString ?? ""
                    let decodedUrl = curUrl.removingPercentEncoding ?? curUrl
                    if activeTab.isLoading {
                        didStartNavigating = true
                    }
                    if !expectedPattern.isEmpty {
                        let matchesSubstring = curUrl.contains(expectedPattern) || decodedUrl.contains(expectedPattern)
                        let matchesRegex: Bool
                        if let regex = regex {
                            let rangeCur = NSRange(curUrl.startIndex..., in: curUrl)
                            let rangeDecoded = NSRange(decodedUrl.startIndex..., in: decodedUrl)
                            matchesRegex = regex.firstMatch(in: curUrl, options: [], range: rangeCur) != nil ||
                                           regex.firstMatch(in: decodedUrl, options: [], range: rangeDecoded) != nil
                        } else {
                            matchesRegex = false
                        }
                        if (matchesSubstring || matchesRegex) && !activeTab.isLoading {
                            sendJSON(connection: connection, object: ["success": true, "message": "Navigated to \(curUrl)", "url": curUrl], origin: origin)
                            return true
                        }
                    } else {
                        let urlChanged = (!initialUrl.isEmpty && curUrl != initialUrl)
                        let finishedAfterStart = activeTab.lastNavigationFinishTime.map { $0 >= startTime } ?? false
                        let alreadyLoaded = (mode == "load" && !activeTab.isLoading && !curUrl.isEmpty)
                        if (alreadyLoaded || didStartNavigating || urlChanged || finishedAfterStart) && !activeTab.isLoading {
                            sendJSON(connection: connection, object: ["success": true, "message": "Navigation finished", "url": curUrl], origin: origin)
                            return true
                        }
                    }
                }
                let timeoutMsg = !expectedPattern.isEmpty ? "Exceeded max wait of \(timeoutMs)ms waiting for navigation to \(expectedPattern)" : "Exceeded max wait of \(timeoutMs)ms waiting for navigation (no navigation observed)"
                sendError(connection: connection, status: "408 Request Timeout", code: "TIMEOUT", message: timeoutMsg, extra: ["reason": "timeout"], origin: origin)

            case "text":
                guard !textPattern.isEmpty else {
                    sendError(connection: connection, status: "400 Bad Request", code: "MISSING_TEXT", message: "Missing 'text' parameter for wait text mode", origin: origin)
                    return true
                }
                let startTime = Date()
                let maxDuration = Double(timeoutMs) / 1000.0
                let escapedText: String = (try? String(data: JSONEncoder().encode(textPattern), encoding: .utf8)) ?? "\"\(textPattern)\""
                let escapedSel: String = selector.isEmpty ? "null" : ((try? String(data: JSONEncoder().encode(selector), encoding: .utf8)) ?? "\"\(selector)\"")

                let checkTextScript = """
                (() => {
                    var targetText = \(escapedText).toLowerCase();
                    var sel = \(escapedSel);
                    var root = null;
                    if (sel) {
                        if (window.__dino && window.__dino.findInTree) {
                            try { root = window.__dino.findInTree(document, sel) || document.querySelector(sel); } catch(e) {}
                        } else {
                            try { root = document.querySelector(sel); } catch(e) {}
                        }
                    } else {
                        root = document.body || document.documentElement;
                    }
                    if (!root) return false;
                    function hasText(node) {
                        if (!node) return false;
                        var txt = (node.innerText || node.textContent || node.value || '').toLowerCase();
                        if (txt.indexOf(targetText) !== -1) return true;
                        if (node.shadowRoot && hasText(node.shadowRoot)) return true;
                        try {
                            var iframes = node.querySelectorAll ? node.querySelectorAll('iframe') : [];
                            for (var i = 0; i < iframes.length; i++) {
                                var fDoc = iframes[i].contentDocument || (iframes[i].contentWindow ? iframes[i].contentWindow.document : null);
                                if (fDoc && hasText(fDoc.body || fDoc.documentElement)) return true;
                            }
                        } catch(e) {}
                        return false;
                    }
                    return hasText(root);
                })()
                """

                await activeTab.driver.ensureDinoScriptInjected()
                var matched = false
                while Date().timeIntervalSince(startTime) < maxDuration {
                    if abortIfTabClosed() { return true }
                    if !activeTab.isLoading {
                        let res = (try? await activeTab.driver.evalIsolated(checkTextScript)) as? Bool ?? false
                        if res {
                            matched = true
                            break
                        }
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }

                if matched {
                    sendJSON(connection: connection, object: ["success": true, "text": textPattern, "message": "Text appeared in page"], origin: origin)
                } else {
                    sendError(connection: connection, status: "408 Request Timeout", code: "TIMEOUT", message: "Timeout waiting for text '\(textPattern)'", extra: ["reason": "timeout"], origin: origin)
                }

            case "state":
                guard !selector.isEmpty else {
                    sendError(connection: connection, status: "400 Bad Request", code: "MISSING_SELECTOR", message: "Missing 'selector' parameter for wait state mode", origin: origin)
                    return true
                }
                let startTime = Date()
                let maxDuration = Double(timeoutMs) / 1000.0
                let escapedSel: String = (try? String(data: JSONEncoder().encode(selector), encoding: .utf8)) ?? "\"\(selector)\""
                let escapedState: String = (try? String(data: JSONEncoder().encode(stateExpected), encoding: .utf8)) ?? "\"\(stateExpected)\""

                let checkStateScript = """
                (() => {
                    var sel = \(escapedSel);
                    var expected = \(escapedState).toLowerCase();
                    var el = null;
                    if (window.__dino && window.__dino.findInTree) {
                        try { el = window.__dino.findInTree(document, sel) || document.querySelector(sel); } catch(e) {}
                    } else {
                        try { el = document.querySelector(sel); } catch(e) {}
                    }
                    if (!el) return expected === 'hidden' || expected === 'detached';
                    var style = window.getComputedStyle(el);
                    var isVisible = (style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0' && (el.offsetWidth > 0 || el.offsetHeight > 0));
                    switch(expected) {
                        case 'visible': return isVisible;
                        case 'hidden': return !isVisible;
                        case 'enabled': return !el.disabled && !el.hasAttribute('disabled');
                        case 'disabled': return Boolean(el.disabled || el.hasAttribute('disabled'));
                        case 'checked': return Boolean(el.checked || el.getAttribute('aria-checked') === 'true');
                        case 'unchecked': return !el.checked && el.getAttribute('aria-checked') !== 'true';
                        case 'focused': return document.activeElement === el;
                        default:
                            if (el.getAttribute(expected) !== null) return true;
                            if (String(el.value || '').toLowerCase() === expected) return true;
                            return false;
                    }
                })()
                """

                await activeTab.driver.ensureDinoScriptInjected()
                var matched = false
                while Date().timeIntervalSince(startTime) < maxDuration {
                    if abortIfTabClosed() { return true }
                    if !activeTab.isLoading {
                        let res = (try? await activeTab.driver.evalIsolated(checkStateScript)) as? Bool ?? false
                        if res {
                            matched = true
                            break
                        }
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }

                if matched {
                    sendJSON(connection: connection, object: ["success": true, "selector": selector, "state": stateExpected, "message": "Element reached state '\(stateExpected)'"], origin: origin)
                } else {
                    sendError(connection: connection, status: "408 Request Timeout", code: "TIMEOUT", message: "Timeout waiting for element '\(selector)' to reach state '\(stateExpected)'", extra: ["reason": "timeout"], origin: origin)
                }

            case "timeout", "sleep", "delay":
                try? await Task.sleep(nanoseconds: UInt64(durationMs) * 1_000_000)
                sendJSON(connection: connection, object: ["success": true, "waitedMs": durationMs], origin: origin)

            default:
                sendError(connection: connection, status: "400 Bad Request", code: "INVALID_WAIT_MODE", message: "Unknown wait mode: \(mode)", origin: origin)
            }
            return true

        default:
            return false
        }
    }
}
