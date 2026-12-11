//
//  AgentCDPRoutes.swift
//  dino
//
//  Created by tarun on 04/11/26.
//

import Foundation
import Network
import AppKit
import WebKit
import CryptoKit

extension DinoCDPWebSocketSession {
    func dispatchCDP(id: Any?, method: String, params: [String: Any], sessionId: String?) async {
        let store = server?.store
        let serverPort = server?.port ?? 9222

        switch method {
        // MARK: - Browser Domain
        case "Browser.getVersion":
            sendResult(id: id, result: [
                "protocolVersion": "1.3",
                "product": "Dino/\(Updater.currentVersion)",
                "revision": "\(Updater.currentBuild)",
                "userAgent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15 Dino/\(Updater.currentVersion)",
                "jsVersion": "1.0.0"
            ], sessionId: sessionId)

        case "Browser.getBrowserContexts":
            sendResult(id: id, result: ["browserContextIds": [] as [String]], sessionId: sessionId)

        case "Browser.close":
            sendResult(id: id, result: [:], sessionId: sessionId)
            if DinoHeadlessManager.isHeadless {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    exit(0)
                }
            }

        // MARK: - Target Domain
        case "Target.setDiscoverTargets":
            self.discoveryEnabled = (params["discover"] as? Bool) ?? true
            sendResult(id: id, result: [:], sessionId: sessionId)
            if self.discoveryEnabled, let store = store {
                for tab in store.tabs {
                    let info = cdpTargetInfo(for: tab, serverPort: serverPort)
                    sendEvent(method: "Target.targetCreated", params: ["targetInfo": info])
                }
            }

        case "Target.getTargets":
            let infos = (store?.tabs ?? []).map { cdpTargetInfo(for: $0, serverPort: serverPort) }
            sendResult(id: id, result: ["targetInfos": infos], sessionId: sessionId)

        case "Target.getTargetInfo":
            let targetIdStr = params["targetId"] as? String
            let matchedTab = targetIdStr.flatMap { tid in store?.tabs.first(where: { $0.id.uuidString == tid }) }
                ?? resolveTargetTab(sessionId: sessionId)
                ?? store?.activeTab
            let info = cdpTargetInfo(for: matchedTab, serverPort: serverPort)
            sendResult(id: id, result: ["targetInfo": info], sessionId: sessionId)

        case "Target.attachToTarget":
            let targetIdStr = params["targetId"] as? String ?? ""
            let matchedTab = targetIdStr.isEmpty
                ? store?.activeTab
                : store?.tabs.first(where: { $0.id.uuidString == targetIdStr })
            guard let tab = matchedTab else {
                sendError(id: id, code: -32000, message: "Target not found", sessionId: sessionId)
                return
            }
            let sessId = UUID().uuidString
            sessionMap[sessId] = tab.id
            sendResult(id: id, result: ["sessionId": sessId], sessionId: sessionId)
            let info = cdpTargetInfo(for: tab, serverPort: serverPort)
            sendEvent(method: "Target.attachedToTarget", params: [
                "sessionId": sessId,
                "targetInfo": info,
                "waitingForDebugger": false
            ])

        case "Target.detachFromTarget":
            if let sessId = params["sessionId"] as? String {
                sessionMap.removeValue(forKey: sessId)
                sendEvent(method: "Target.detachedFromTarget", params: ["sessionId": sessId])
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Target.createTarget":
            let urlStr = params["url"] as? String
            let parsedURL: URL? = urlStr.flatMap { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                if trimmed.contains("://") || trimmed.hasPrefix("about:") || trimmed.hasPrefix("file:") || trimmed.hasPrefix("javascript:") || trimmed.hasPrefix("dino:") {
                    return URL(string: trimmed)
                }
                return URLParser.parse(trimmed)
            }
            if let targetURL = parsedURL,
               let violation = DinoAgentServer.shared.validateNavigationURL(targetURL, allowLocalFiles: false) {
                sendError(id: id, code: -32000, message: violation.message, sessionId: sessionId)
                return
            }
            guard let store = store else {
                sendError(id: id, code: -32000, message: "Browser store unavailable", sessionId: sessionId)
                return
            }
            let tab = store.newTab(url: parsedURL)
            DinoCDPSessionManager.shared.notifyTargetCreated(tab: tab, serverPort: serverPort)
            sendResult(id: id, result: ["targetId": tab.id.uuidString], sessionId: sessionId)

        case "Target.closeTarget":
            let targetIdStr = params["targetId"] as? String
            if let uuid = targetIdStr.flatMap({ UUID(uuidString: $0) }) {
                store?.closeTab(id: uuid)
                DinoCDPSessionManager.shared.notifyTargetDestroyed(tabId: uuid.uuidString)
            }
            sendResult(id: id, result: ["success": true], sessionId: sessionId)

        case "Target.activateTarget":
            let targetIdStr = params["targetId"] as? String
            if let uuid = targetIdStr.flatMap({ UUID(uuidString: $0) }) {
                store?.selectTab(id: uuid)
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Target.setAutoAttach":
            let autoAttach = (params["autoAttach"] as? Bool) ?? true
            self.autoAttachEnabled = autoAttach
            sendResult(id: id, result: [:], sessionId: sessionId)
            if autoAttach, let store = store {
                for tab in store.tabs where !sessionMap.values.contains(tab.id) {
                    let info = cdpTargetInfo(for: tab, serverPort: serverPort)
                    let sessId = UUID().uuidString
                    sessionMap[sessId] = tab.id
                    sendEvent(method: "Target.attachedToTarget", params: [
                        "sessionId": sessId,
                        "targetInfo": info,
                        "waitingForDebugger": false
                    ])
                }
            }

        // MARK: - DOM Domain
        case "DOM.getDocument":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let maxDepth = (params["depth"] as? Int) ?? 3
            let domScript = """
            return (() => {
                let nextId = 1;
                function serialize(node, depth) {
                    const id = nextId++;
                    const obj = {
                        nodeId: id,
                        backendNodeId: id,
                        nodeType: node.nodeType,
                        nodeName: node.nodeName || '',
                        localName: (node.localName || '').toLowerCase(),
                        nodeValue: node.nodeValue || ''
                    };
                    if (node.nodeType === 9) {
                        obj.documentURL = document.location ? document.location.href : '';
                        obj.baseURL = document.baseURI || obj.documentURL;
                    }
                    if (node.attributes && node.attributes.length > 0) {
                        const attrs = [];
                        for (let i = 0; i < node.attributes.length; i++) {
                            attrs.push(node.attributes[i].name, node.attributes[i].value);
                        }
                        obj.attributes = attrs;
                    }
                    const childCount = node.childNodes ? node.childNodes.length : 0;
                    obj.childNodeCount = childCount;
                    if (depth !== 0 && childCount > 0) {
                        const children = [];
                        const nextDepth = depth < 0 ? -1 : depth - 1;
                        for (let i = 0; i < Math.min(childCount, 200); i++) {
                            children.push(serialize(node.childNodes[i], nextDepth));
                        }
                        obj.children = children;
                    }
                    return obj;
                }
                return serialize(document, maxDepth);
            })();
            """
            if let root = try? await tab.webView.callAsyncJavaScript(domScript, arguments: ["maxDepth": maxDepth], in: nil, contentWorld: .page) as? [String: Any] {
                sendResult(id: id, result: ["root": root], sessionId: sessionId)
            } else {
                sendError(id: id, code: -32000, message: "Failed to serialize document", sessionId: sessionId)
            }

        case "DOM.querySelector", "DOM.querySelectorAll":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let selector = params["selector"] as? String ?? ""
            let isAll = (method == "DOM.querySelectorAll")
            let qScript = """
            return (() => {
                if (!selector) return isAll ? [] : 0;
                const all = Array.from(document.querySelectorAll('*'));
                const idOf = (el) => {
                    const idx = all.indexOf(el);
                    return idx >= 0 ? idx + 2 : 0;
                };
                if (isAll) {
                    return Array.from(document.querySelectorAll(selector)).map(idOf).filter(n => n > 0);
                }
                const match = document.querySelector(selector);
                return match ? idOf(match) : 0;
            })();
            """
            if let val = try? await tab.webView.callAsyncJavaScript(qScript, arguments: ["selector": selector, "isAll": isAll], in: nil, contentWorld: .page) {
                if isAll {
                    sendResult(id: id, result: ["nodeIds": (val as? [Int]) ?? []], sessionId: sessionId)
                } else {
                    sendResult(id: id, result: ["nodeId": (val as? Int) ?? 0], sessionId: sessionId)
                }
            } else {
                sendError(id: id, code: -32000, message: "DOM query failed for selector '\(selector)'", sessionId: sessionId)
            }

        case "DOM.getBoxModel":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let nodeId = (params["nodeId"] as? Int) ?? 0
            let boxScript = """
            return (() => {
                const all = Array.from(document.querySelectorAll('*'));
                const el = (nodeId >= 2) ? all[nodeId - 2] : document.documentElement;
                if (!el || !el.getBoundingClientRect) return null;
                const r = el.getBoundingClientRect();
                const quad = [r.left, r.top, r.right, r.top, r.right, r.bottom, r.left, r.bottom];
                return { content: quad, padding: quad, border: quad, margin: quad, width: Math.round(r.width), height: Math.round(r.height) };
            })();
            """
            if let model = try? await tab.webView.callAsyncJavaScript(boxScript, arguments: ["nodeId": nodeId], in: nil, contentWorld: .page) as? [String: Any] {
                sendResult(id: id, result: ["model": model], sessionId: sessionId)
            } else {
                sendError(id: id, code: -32000, message: "Could not compute box model for node", sessionId: sessionId)
            }

        // MARK: - Page Domain
        case "Page.navigate":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let urlStr = (params["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedURL: URL?
            if urlStr.contains("://") || urlStr.hasPrefix("about:") || urlStr.hasPrefix("file:") || urlStr.hasPrefix("javascript:") || urlStr.hasPrefix("dino:") {
                resolvedURL = URL(string: urlStr)
            } else {
                resolvedURL = URLParser.parse(urlStr)
            }
            guard let url = resolvedURL, let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
                sendError(id: id, code: -32000, message: "Invalid URL", sessionId: sessionId)
                return
            }
            if let violation = DinoAgentServer.shared.validateNavigationURL(url, allowLocalFiles: true) {
                sendError(id: id, code: -32000, message: violation.message, sessionId: sessionId)
                return
            }
            tab.load(url: url)
            await tab.waitForNavigationSettled(timeout: 15.0)
            let frameId = tab.id.uuidString
            let loaderId = UUID().uuidString
            var navResult: [String: Any] = ["frameId": frameId, "loaderId": loaderId]
            if let err = tab.lastNavigationError {
                navResult["errorText"] = err
            }
            sendResult(id: id, result: navResult, sessionId: sessionId)

        case "Page.reload":
            let tab = resolveTargetTab(sessionId: sessionId)
            tab?.webView.reload()
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Page.getFrameTree":
            let tab = resolveTargetTab(sessionId: sessionId)
            let frameId = tab?.id.uuidString ?? UUID().uuidString
            let securityOrigin: String
            if let u = tab?.webView.url ?? tab?.url, let scheme = u.scheme, let host = u.host {
                securityOrigin = u.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
            } else {
                securityOrigin = "null"
            }
            let frameObj: [String: Any] = [
                "id": frameId,
                "loaderId": frameId,
                "url": (tab?.webView.url ?? tab?.url)?.absoluteString ?? "",
                "securityOrigin": securityOrigin,
                "mimeType": "text/html"
            ]
            sendResult(id: id, result: ["frameTree": ["frame": frameObj, "childFrames": []]], sessionId: sessionId)

        case "Page.captureScreenshot":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            do {
                let img = try await tab.webView.takeSnapshot(configuration: nil)
                if let png = img.pngData {
                    sendResult(id: id, result: ["data": png.base64EncodedString()], sessionId: sessionId)
                } else {
                    sendError(id: id, code: -32000, message: "Screenshot encoding failed", sessionId: sessionId)
                }
            } catch {
                sendError(id: id, code: -32000, message: error.localizedDescription, sessionId: sessionId)
            }

        case "Page.bringToFront":
            if let tab = resolveTargetTab(sessionId: sessionId) {
                store?.selectTab(id: tab.id)
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Page.close":
            if let tab = resolveTargetTab(sessionId: sessionId) {
                let idStr = tab.id.uuidString
                store?.closeTab(id: tab.id)
                DinoCDPSessionManager.shared.notifyTargetDestroyed(tabId: idStr)
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Page.getNavigationHistory":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let bf = tab.webView.backForwardList
            var entries: [[String: Any]] = []
            for (idx, item) in bf.backList.enumerated() {
                entries.append(["id": idx + 1, "url": item.url.absoluteString, "title": item.title ?? "", "userTypedURL": item.initialURL.absoluteString])
            }
            let currentIndex = entries.count
            if let cur = bf.currentItem {
                entries.append(["id": entries.count + 1, "url": cur.url.absoluteString, "title": cur.title ?? "", "userTypedURL": cur.initialURL.absoluteString])
            } else {
                let urlStr = (tab.webView.url ?? tab.url)?.absoluteString ?? "about:blank"
                entries.append(["id": entries.count + 1, "url": urlStr, "title": tab.title, "userTypedURL": urlStr])
            }
            for item in bf.forwardList {
                entries.append(["id": entries.count + 1, "url": item.url.absoluteString, "title": item.title ?? "", "userTypedURL": item.initialURL.absoluteString])
            }
            sendResult(id: id, result: ["currentIndex": currentIndex, "entries": entries], sessionId: sessionId)

        case "Page.addScriptToEvaluateOnNewDocument":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let source = params["source"] as? String ?? ""
            let scriptId = UUID().uuidString
            if !source.isEmpty {
                let userScript = WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
                tab.webView.configuration.userContentController.addUserScript(userScript)
            }
            sendResult(id: id, result: ["identifier": scriptId], sessionId: sessionId)

        case "Page.printToPDF":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            do {
                let pdfData = try await tab.generatePDF(configuration: WKPDFConfiguration())
                sendResult(id: id, result: ["data": pdfData.base64EncodedString()], sessionId: sessionId)
            } catch {
                sendError(id: id, code: -32000, message: error.localizedDescription, sessionId: sessionId)
            }

        // MARK: - Runtime Domain
        case "Runtime.evaluate":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let expr = params["expression"] as? String ?? ""
            let awaitPromise = (params["awaitPromise"] as? Bool) ?? false
            do {
                let res: Any?
                if awaitPromise {
                    res = try await tab.webView.callAsyncJavaScript("return await (\(expr));", arguments: [:], in: nil, contentWorld: .page)
                } else {
                    res = try await tab.webView.evaluateJavaScript(expr)
                }
                let ro = cdpRemoteObject(from: res)
                sendResult(id: id, result: ["result": ro], sessionId: sessionId)
            } catch {
                sendResult(id: id, result: [
                    "result": ["type": "undefined"],
                    "exceptionDetails": [
                        "text": error.localizedDescription,
                        "lineNumber": 1,
                        "columnNumber": 1
                    ]
                ], sessionId: sessionId)
            }

        case "Runtime.callFunctionOn":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let decl = params["functionDeclaration"] as? String ?? ""
            let expr = "(\(decl))()"
            do {
                let res = try await tab.webView.evaluateJavaScript(expr)
                let ro = cdpRemoteObject(from: res)
                sendResult(id: id, result: ["result": ro], sessionId: sessionId)
            } catch {
                sendResult(id: id, result: [
                    "result": ["type": "undefined"],
                    "exceptionDetails": ["text": error.localizedDescription]
                ], sessionId: sessionId)
            }

        // MARK: - Input Domain
        case "Input.dispatchMouseEvent":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let type = params["type"] as? String ?? "mousePressed"
            let x = (params["x"] as? NSNumber)?.doubleValue ?? 0
            let y = (params["y"] as? NSNumber)?.doubleValue ?? 0
            let button = params["button"] as? String ?? "left"
            let clickCount = (params["clickCount"] as? Int) ?? 1

            if type == "mousePressed" {
                var act = DinoAction()
                act.action = button == "right" ? "right_click" : (clickCount >= 2 ? "dblclick" : "click")
                act.x = CGFloat(x)
                act.y = CGFloat(y)
                act.native = true
                _ = try? await tab.performAction(act)
            } else if type == "mouseMoved" {
                var act = DinoAction()
                act.action = "hover"
                act.x = CGFloat(x)
                act.y = CGFloat(y)
                act.native = true
                _ = try? await tab.performAction(act)
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Input.dispatchKeyEvent":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let keyEventType = params["type"] as? String ?? "keyDown"
            guard keyEventType == "keyDown" || keyEventType == "rawKeyDown" || keyEventType == "char" else {
                sendResult(id: id, result: [:], sessionId: sessionId)
                return
            }
            let text = params["text"] as? String
            let key = params["key"] as? String
            if keyEventType == "char" {
                if let t = text, !t.isEmpty {
                    var act = DinoAction()
                    act.action = "type"
                    act.text = t
                    act.native = true
                    _ = try? await tab.performAction(act)
                }
            } else if keyEventType == "keyDown" {
                if let t = text, !t.isEmpty, (key == nil || key?.count == 1) {
                    var act = DinoAction()
                    act.action = "type"
                    act.text = t
                    act.native = true
                    _ = try? await tab.performAction(act)
                } else if let k = key, !k.isEmpty {
                    var act = DinoAction()
                    act.action = "press"
                    act.key = k
                    act.native = true
                    _ = try? await tab.performAction(act)
                }
            } else if keyEventType == "rawKeyDown" {
                if let k = key, k.count > 1 {
                    var act = DinoAction()
                    act.action = "press"
                    act.key = k
                    act.native = true
                    _ = try? await tab.performAction(act)
                }
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Input.insertText":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let text = params["text"] as? String ?? ""
            let act = DinoAction(action: "type", text: text, native: true)
            _ = try? await tab.performAction(act)
            sendResult(id: id, result: [:], sessionId: sessionId)

        // MARK: - Network, Storage & Emulation Domain
        case "Network.getCookies", "Storage.getCookies":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let urls = params["urls"] as? [String] ?? []
            let hosts = Set(urls.compactMap { URL(string: $0)?.host?.lowercased() })
            let allCookies = await tab.webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            let mapped: [[String: Any]] = allCookies.filter { cookie in
                guard !hosts.isEmpty else { return true }
                let cd = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return hosts.contains(where: { $0 == cd || $0.hasSuffix("." + cd) })
            }.map { cookie in
                [
                    "name": cookie.name,
                    "value": cookie.value,
                    "domain": cookie.domain,
                    "path": cookie.path,
                    "expires": cookie.expiresDate?.timeIntervalSince1970 ?? -1,
                    "size": cookie.name.count + cookie.value.count,
                    "httpOnly": cookie.isHTTPOnly,
                    "secure": cookie.isSecure,
                    "session": cookie.isSessionOnly
                ]
            }
            sendResult(id: id, result: ["cookies": mapped], sessionId: sessionId)

        case "Network.setCookie", "Network.setCookies", "Storage.setCookies":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let list: [[String: Any]] = (params["cookies"] as? [[String: Any]]) ?? [params]
            let storeCookies = tab.webView.configuration.websiteDataStore.httpCookieStore
            let fallbackDomain = tab.webView.url?.host ?? tab.url?.host ?? "localhost"
            var anyFailed = false
            for item in list {
                guard let name = item["name"] as? String, let value = item["value"] as? String else {
                    anyFailed = true
                    continue
                }
                let domain = (item["domain"] as? String) ?? URL(string: item["url"] as? String ?? "")?.host ?? fallbackDomain
                var props: [HTTPCookiePropertyKey: Any] = [
                    .name: name,
                    .value: value,
                    .domain: domain,
                    .path: (item["path"] as? String) ?? "/"
                ]
                if item["secure"] as? Bool == true { props[.secure] = "TRUE" }
                if item["httpOnly"] as? Bool == true { props[HTTPCookiePropertyKey(rawValue: "HttpOnly")] = "TRUE" }
                if let exp = (item["expires"] as? NSNumber)?.doubleValue, exp > 0 {
                    props[.expires] = Date(timeIntervalSince1970: exp)
                }
                if let cookie = HTTPCookie(properties: props) {
                    await storeCookies.setCookie(cookie)
                } else {
                    anyFailed = true
                }
            }
            if method == "Network.setCookie" {
                sendResult(id: id, result: ["success": !anyFailed], sessionId: sessionId)
            } else {
                sendResult(id: id, result: [:], sessionId: sessionId)
            }

        case "Network.deleteCookies", "Network.clearBrowserCookies", "Storage.clearCookies":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let cookieStore = tab.webView.configuration.websiteDataStore.httpCookieStore
            let cookies = await cookieStore.allCookies()
            let filterName = params["name"] as? String
            let filterDomain = (params["domain"] as? String)?.lowercased()
            for cookie in cookies {
                if let fn = filterName, cookie.name != fn { continue }
                if let fd = filterDomain, !cookie.domain.lowercased().contains(fd) { continue }
                await cookieStore.deleteCookie(cookie)
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Emulation.setUserAgentOverride":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let ua = params["userAgent"] as? String
            tab.webView.customUserAgent = (ua?.isEmpty == false) ? ua : nil
            sendResult(id: id, result: [:], sessionId: sessionId)

        // MARK: - Session & Lifecycle Handshake Acks
        case "Runtime.enable":
            sendResult(id: id, result: [:], sessionId: sessionId)
            if let tab = resolveTargetTab(sessionId: sessionId) {
                let originUrl = (tab.webView.url ?? tab.url)?.absoluteString ?? ""
                let originHost = (tab.webView.url ?? tab.url)?.host ?? ""
                sendEvent(method: "Runtime.executionContextCreated", params: [
                    "context": [
                        "id": 1,
                        "origin": originHost.isEmpty ? originUrl : originHost,
                        "name": "",
                        "uniqueId": tab.id.uuidString,
                        "auxData": ["isDefault": true, "type": "default", "frameId": tab.id.uuidString]
                    ]
                ], sessionId: sessionId)
            }

        case "Page.enable", "Page.disable", "Page.setLifecycleEventsEnabled", "Runtime.disable",
             "Runtime.runIfWaitingForDebugger", "Network.enable", "Network.disable",
             "Network.setExtraHTTPHeaders", "Fetch.enable", "Fetch.disable",
             "DOM.enable", "DOM.disable",
             "Log.enable", "Log.disable", "Security.enable",
             "Emulation.setDeviceMetricsOverride", "Emulation.clearDeviceMetricsOverride":
            sendResult(id: id, result: [:], sessionId: sessionId)

        // MARK: - Unsupported CDP Methods
        default:
            sendError(id: id, code: -32601, message: "CDP method '\(method)' is not supported by Dino", sessionId: sessionId)
        }
    }
}

// MARK: - DinoAgentServer CDP Discovery & Upgrade Extensions

extension DinoAgentServer {
    func handleCDPWebSocketUpgrade(path: String, headers: [String: String], connection: DinoConnection) {
        guard let nwConn = connection.nwConnection else {
            sendError(connection: connection, status: "400 Bad Request", code: "WS_REQUIRES_TCP", message: "CDP WebSocket upgrade requires TCP connection")
            return
        }
        guard let key = headers["sec-websocket-key"]?.trimmingCharacters(in: .whitespaces), !key.isEmpty else {
            sendError(connection: connection, status: "400 Bad Request", code: "MISSING_KEY", message: "Missing Sec-WebSocket-Key")
            return
        }

        // Validate Origin header to protect against Cross-Site WebSocket Hijacking (CSWSH)
        if let origin = headers["origin"], !origin.isEmpty, !Self.isAllowedOrigin(origin) {
            sendError(connection: connection, status: "403 Forbidden", code: "FORBIDDEN", message: "Forbidden Origin: Cross-origin WebSocket access is disallowed")
            return
        }

        let magic = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data((key + magic).utf8))
        let acceptKey = Data(digest).base64EncodedString()

        var protoHeader = ""
        if let proto = headers["sec-websocket-protocol"] {
            let parts = proto.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            // Never echo secrets (like bearer tokens passed via Sec-WebSocket-Protocol) or CRLF-containing headers
            if let safeProto = parts.first(where: { p in
                !p.isEmpty &&
                p.lowercased() != "token" &&
                !p.contains("\r") && !p.contains("\n") &&
                !Self.constantTimeEquals(p, self.token) &&
                p.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil
            }) {
                protoHeader = "Sec-WebSocket-Protocol: \(safeProto)\r\n"
            }
        }

        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(acceptKey)\r\n\(protoHeader)\r\n"
        let responseData = Data(response.utf8)

        connection.send(responseData) { [weak self] ok in
            guard let self = self, ok else {
                connection.close()
                return
            }
            Task { @MainActor in
                DinoCDPSessionManager.shared.startSession(
                    connection: nwConn,
                    path: path,
                    server: self
                )
            }
        }
    }

    func handleCDPDiscoveryRoute(method: String, cleanPath: String, queryString: String, bodyData: Data?, queryItem: (String) -> String?, connection: DinoConnection, origin: String?) -> Bool {
        guard let store = self.store else { return false }

        switch (method, cleanPath) {
        case ("GET", "/json/version"), ("GET", "/devtools/version"):
            let browserId = "00000000-0000-0000-0000-000000000000"
            let wsUrl = "ws://127.0.0.1:\(self.port)/devtools/browser/\(browserId)?token=\(self.token)"
            let versionObj: [String: Any] = [
                "Browser": "Dino/\(Updater.currentVersion)",
                "Protocol-Version": "1.3",
                "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15 Dino/\(Updater.currentVersion)",
                "V8-Version": "1.0.0",
                "WebKit-Version": "605.1.15",
                "webSocketDebuggerUrl": wsUrl
            ]
            sendJSON(connection: connection, object: versionObj, origin: origin)
            return true

        case ("GET", "/json"), ("GET", "/json/list"):
            let targets = store.tabs.map { tab -> [String: Any] in
                cdpTargetJSON(for: tab, serverPort: self.port, token: self.token)
            }
            sendJSON(connection: connection, object: targets, origin: origin)
            return true

        case ("GET", "/json/protocol"):
            let protocolObj: [String: Any] = [
                "domains": [
                    ["domain": "Target", "version": "1.3"],
                    ["domain": "Browser", "version": "1.3"],
                    ["domain": "Page", "version": "1.3"],
                    ["domain": "Runtime", "version": "1.3"],
                    ["domain": "Input", "version": "1.3"],
                    ["domain": "Network", "version": "1.3"],
                    ["domain": "Log", "version": "1.3"],
                    ["domain": "Emulation", "version": "1.3"]
                ]
            ]
            sendJSON(connection: connection, object: protocolObj, origin: origin)
            return true

        case ("GET", "/json/new"), ("PUT", "/json/new"):
            var targetURL: URL? = nil
            var allowLocal = false
            if let qURL = queryItem("url"), !qURL.isEmpty {
                targetURL = qURL.contains("://") || qURL.hasPrefix("about:") ? URL(string: qURL) : URLParser.parse(qURL)
            } else if let bodyData = bodyData,
                      let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
                      let urlStr = json["url"] as? String, !urlStr.isEmpty {
                allowLocal = (json["allowLocalFiles"] as? Bool) ?? false
                targetURL = urlStr.contains("://") || urlStr.hasPrefix("about:") ? URL(string: urlStr) : URLParser.parse(urlStr)
            }
            if let targetURL,
               let violation = DinoAgentServer.shared.validateNavigationURL(targetURL, allowLocalFiles: allowLocal) {
                sendError(connection: connection, status: violation.status, code: violation.code, message: violation.message, origin: origin)
                return true
            }
            let newTab = store.newTab(url: targetURL)
            DinoCDPSessionManager.shared.notifyTargetCreated(tab: newTab, serverPort: self.port)
            let targetObj = cdpTargetJSON(for: newTab, serverPort: self.port, token: self.token)
            sendJSON(connection: connection, object: targetObj, origin: origin)
            return true

        case ("GET", _) where cleanPath.hasPrefix("/json/activate/"):
            let tabIdStr = String(cleanPath.dropFirst("/json/activate/".count))
            if let tab = self.resolveTab(id: tabIdStr) {
                store.selectTab(id: tab.id)
                sendResponse(connection: connection, status: "200 OK", body: "Target activated", origin: origin)
            } else {
                sendResponse(connection: connection, status: "404 Not Found", body: "No such target", origin: origin)
            }
            return true

        case ("GET", _) where cleanPath.hasPrefix("/json/close/"):
            let tabIdStr = String(cleanPath.dropFirst("/json/close/".count))
            if let tab = self.resolveTab(id: tabIdStr) {
                let idStr = tab.id.uuidString
                store.closeTab(id: tab.id)
                DinoCDPSessionManager.shared.notifyTargetDestroyed(tabId: idStr)
                sendResponse(connection: connection, status: "200 OK", body: "Target is closing", origin: origin)
            } else {
                sendResponse(connection: connection, status: "404 Not Found", body: "No such target", origin: origin)
            }
            return true

        default:
            return false
        }
    }
}
