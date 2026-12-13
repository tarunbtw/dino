//
//  Tab+Navigation.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import WebKit
import UniformTypeIdentifiers

// MARK: - WKNavigationDelegate
extension Tab: WKNavigationDelegate {
    // MARK: - Navigation Policy & Security Scheme Validation
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences)
            return
        }

        // Shift-click link hover preview (Peek)
        if navigationAction.modifierFlags.contains(.shift),
           navigationAction.navigationType == .linkActivated,
           let targetURL = navigationAction.request.url,
           ["http", "https"].contains(targetURL.scheme?.lowercased() ?? "") {
            self.onRequestPeek?(targetURL)
            decisionHandler(.cancel, preferences)
            return
        }

        // Security scheme & network block validation
        if let targetURL = navigationAction.request.url {
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if isPendingMockHTML && isMainFrame {
                decisionHandler(.allow, preferences)
                return
            }
            let urlString = targetURL.absoluteString
            for pattern in self.blockedURLPatterns {
                if Self.matchesRoutePattern(urlString, pattern: pattern) {
                    appendConsoleEntry(level: .warn, message: "[Network Block] Cancelled navigation matching '\(pattern)': \(urlString)")
                    if isMainFrame {
                        let msg = "Navigation blocked by route rule '\(pattern)'"
                        self.isLoading = false
                        self.lastNavigationFinishTime = Date()
                        self.lastNavigationError = msg
                        self.lastFailedNavigationSeq = self.navigationSeq
                        self.networkEntries.append(NetworkEntry(
                            method: (navigationAction.request.httpMethod ?? "GET").uppercased(),
                            url: urlString,
                            status: 0,
                            durationMs: 0,
                            type: "document",
                            error: msg
                        ))
                    }
                    decisionHandler(.cancel, preferences)
                    return
                }
            }

            if isMainFrame && (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET",
               let matchedMock = self.mockRoutes.first(where: { m in
                   guard let pattern = m["url"] as? String, !(m["block"] as? Bool ?? false) else { return false }
                   if let mMethod = (m["method"] as? String)?.uppercased(), mMethod != "GET" { return false }
                   return Self.matchesRoutePattern(urlString, pattern: pattern)
               }) {
                let mockStatus = (matchedMock["status"] as? Int) ?? 200
                let bodyStr: String
                let defaultCT: String
                if let rawObj = matchedMock["responseBody"] ?? matchedMock["body"] {
                    if !(rawObj is String), JSONSerialization.isValidJSONObject(rawObj),
                       let data = try? JSONSerialization.data(withJSONObject: rawObj),
                       let jsonText = String(data: data, encoding: .utf8) {
                        bodyStr = jsonText
                        defaultCT = "application/json"
                    } else {
                        bodyStr = "\(rawObj)"
                        let trimmed = bodyStr.trimmingCharacters(in: .whitespacesAndNewlines)
                        defaultCT = (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) ? "application/json" : (trimmed.hasPrefix("<") ? "text/html" : "text/plain")
                    }
                } else {
                    bodyStr = ""
                    defaultCT = "text/plain"
                }
                let mimeType = (matchedMock["contentType"] as? String) ?? defaultCT
                let seq = self.navigationSeq
                self.supersededByMockSeq = seq
                decisionHandler(.cancel, preferences)
                DispatchQueue.main.async { [weak self, weak webView] in
                    guard let self, let webView, self.navigationSeq == seq else { return }
                    self.pendingMockStatus = mockStatus
                    self.pendingMockBody = bodyStr
                    self.isPendingMockHTML = true
                    let nav = webView.load(Data(bodyStr.utf8), mimeType: mimeType, characterEncodingName: "utf-8", baseURL: targetURL)
                    self.mockNavigation = nav
                    self.currentNavigation = nav
                    self.recordNavigation(nav, for: seq)
                }
                return
            }

            // Domain allowlist policy enforcement
            if let host = targetURL.host, !host.isEmpty, !DinoAgentServer.shared.isDomainAllowed(host) {
                DinoAgentServer.shared.recordSecurityAudit(type: "navigation_blocked", message: "Navigation to unlisted domain '\(host)' blocked by policy", isBlocked: true)
                appendConsoleEntry(level: .warn, message: "[Security Policy] Blocked navigation to '\(host)' not in domain allowlist")
                decisionHandler(.cancel, preferences)
                return
            }

            let scheme = targetURL.scheme?.lowercased() ?? ""
            if scheme == "file" {
                let resolvedPath = targetURL.standardizedFileURL.resolvingSymlinksInPath().path
                if DinoAgentServer.isSensitivePath(resolvedPath) {
                    DinoAgentServer.shared.recordSecurityAudit(type: "sensitive_file_blocked", message: "Blocked navigation to sensitive file: \(resolvedPath)", isBlocked: true)
                    decisionHandler(.cancel, preferences)
                    return
                }
                if allowNextFileNavigation {
                    allowNextFileNavigation = false
                    decisionHandler(.allow, preferences)
                    return
                }
                if webView.url?.isFileURL == true {
                    let currentDir = webView.url!.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path
                    if resolvedPath.hasPrefix(currentDir + "/") || resolvedPath == currentDir {
                        decisionHandler(.allow, preferences)
                        return
                    }
                }
                decisionHandler(.cancel, preferences)
                return
            } else if scheme == "dino" && webView.url?.scheme != "dino" {
                decisionHandler(.cancel, preferences)
                return
            }
        }

        decisionHandler(.allow, preferences)
    }

    // MIME type & Content-Disposition check for downloads (.zip, .dmg, .pkg, images with attachment header, etc.)
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse {
            self.lastDocumentHTTPStatus = http.statusCode
        }
        // A redirect (3xx) has nowhere to be shown and carries no content of its own, but must be followed
        if let http = navigationResponse.response as? HTTPURLResponse, (300...399).contains(http.statusCode) {
            decisionHandler(.allow)
            return
        }
        // A server that says "attachment" means a file to keep (like Wallhaven wallpaper downloads)
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    // Connect WebKit downloads to DownloadManager
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        let originalURL = navigationAction.request.url ?? URL(string: "about:blank")!
        DownloadManager.shared.register(download, from: originalURL)
        if self.isBlank || self.webView.url == nil {
            onRequestCloseTab?()
        }
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        let originalURL = navigationResponse.response.url ?? URL(string: "about:blank")!
        let suggested = navigationResponse.response.suggestedFilename ?? "download"
        DownloadManager.shared.register(download, from: originalURL, suggestedFilename: suggested)
        if self.isBlank || self.webView.url == nil {
            onRequestCloseTab?()
        }
    }

    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, contextMenuDidCreateDownload download: WKDownload) {
        let originalURL = webView.url ?? URL(string: "about:blank")!
        DownloadManager.shared.register(download, from: originalURL)
    }

    // TLS Certificate Validation & Security Challenges
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            if let serverTrust = challenge.protectionSpace.serverTrust {
                var secError: CFError?
                let isValid = SecTrustEvaluateWithError(serverTrust, &secError)
                if isValid {
                    completionHandler(.useCredential, URLCredential(trust: serverTrust))
                    return
                }

                let host = challenge.protectionSpace.host.lowercased()
                let isLoopback = (host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]")
                if DinoHeadlessManager.isHeadless {
                    if isLoopback {
                        completionHandler(.useCredential, URLCredential(trust: serverTrust))
                    } else {
                        DinoAgentServer.shared.recordSecurityAudit(type: "tls_rejected", message: "Rejected untrusted TLS certificate in headless mode for remote host '\(host)'", isBlocked: true)
                        completionHandler(.performDefaultHandling, nil)
                    }
                    return
                }
                let alert = NSAlert()
                alert.messageText = "Security Warning: Untrusted Certificate"
                alert.informativeText = "The certificate for \"\(host)\" is invalid or self-signed. Visiting this site may compromise your privacy.\n\nDo you want to continue anyway?"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Continue Anyway")

                if let sheetWindow = webView.window ?? NSApp.keyWindow ?? NSApp.mainWindow {
                    alert.beginSheetModal(for: sheetWindow) { response in
                        if response == .alertSecondButtonReturn {
                            completionHandler(.useCredential, URLCredential(trust: serverTrust))
                        } else {
                            completionHandler(.performDefaultHandling, nil)
                        }
                    }
                    return
                }
                completionHandler(.performDefaultHandling, nil)
                return
            }
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation === self.offlineNavigation {
            self.offlineNavigation = nil
            self.isLoading = false
            self.updateNavigationState()
            return
        }
        let navSeq = sequence(for: navigation) ?? self.navigationSeq
        guard navSeq >= self.navigationSeq else { return }
        if let curNav = self.currentNavigation, navigation != curNav {
            return
        }
        if navigation === self.mockNavigation {
            self.mockNavigation = nil
            self.isPendingMockHTML = false
            if self.supersededByMockSeq == navSeq {
                self.supersededByMockSeq = 0
            }
        }
        self.allowNextFileNavigation = false
        self.isLoading = false
        self.committedNavigationSeq = navSeq
        self.finishedNavigationSeq = navSeq
        self.lastNavigationError = nil
        self.lastNavigationFinishTime = Date()
        self.syncMockRoutes()
        self.updateNavigationState()
        self.checkMediaPlayback()
        DinoCDPSessionManager.shared.notifyFrameNavigated(tab: self)
        if let start = self.lastNavigationStartTime {
            let elapsed = Int(Date().timeIntervalSince(start) * 1000.0)
            if let idx = self.networkEntries.lastIndex(where: { $0.type == "document" }) {
                let old = self.networkEntries[idx]
                self.networkEntries[idx] = NetworkEntry(
                    id: old.id,
                    method: old.method,
                    url: webView.url?.absoluteString ?? old.url,
                    status: self.lastDocumentHTTPStatus,
                    durationMs: max(1, elapsed),
                    timestamp: old.timestamp,
                    type: "document",
                    error: self.lastDocumentHTTPStatus >= 400 ? "HTTP \(self.lastDocumentHTTPStatus)" : nil
                )
            }
        }
        DinoAgentServer.shared.broadcastEvent(name: "navigation", payload: [
            "tabId": self.id.uuidString,
            "url": webView.url?.absoluteString ?? self.url?.absoluteString ?? "",
            "title": webView.title ?? self.title,
            "isLoading": false
        ])
        DinoCDPSessionManager.shared.notifyLoadEventFired(tab: self)
        if webView.magnification != 1.0 {
            webView.setMagnification(1.0, centeredAt: .zero)
        }
        if navigation === self.offlineNavigation {
            self.offlineNavigation = nil
        }
        if let currentURL = webView.url, !self.isShowingOfflinePage {
            fetchFavicon(for: currentURL)

            // Record visited page in HistoryStore (only for user profile, bypassed in Incognito mode and Agent profiles)
            if !self.isIncognito && self.profileType == .user {
                HistoryStore.shared.addVisit(url: currentURL, title: self.title)
            }

            // Apply persistently zapped elements for this domain
            if let host = currentURL.host {
                let css = ZapperStore.shared.cssRule(for: host)
                if !css.isEmpty,
                   let cssData = try? JSONSerialization.data(withJSONObject: [css]),
                   let jsonArray = String(data: cssData, encoding: .utf8) {
                    let injectScript = """
                    (function() {
                        let s = document.getElementById('dino-zapped-rules');
                        if (!s) {
                            s = document.createElement('style');
                            s.id = 'dino-zapped-rules';
                            (document.head || document.documentElement).appendChild(s);
                        }
                        s.textContent = (\(jsonArray))[0];
                    })();
                    """
                    webView.evaluateJavaScript(injectScript, completionHandler: nil)
                }
            }

            let js = "document.querySelector(\"link[rel~='icon'], link[rel='shortcut icon']\")?.href || \"\""
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                guard let self = self,
                      let hrefString = result as? String,
                      !hrefString.isEmpty,
                      let iconURL = URL(string: hrefString),
                      let scheme = iconURL.scheme?.lowercased(),
                      scheme == "http" || scheme == "https",
                      let iconHost = iconURL.host,
                      !iconHost.isLocalOrPrivateHost,
                      let host = currentURL.host else { return }
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if let image = await FaviconService.shared.loadFavicon(fromDirectURL: iconURL, host: host) {
                        if self.url?.host == host || self.webView.url?.host == host {
                            self.favicon = image
                        }
                    }
                }
            }
        }
        self.onDidFinishNavigation?()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navigation === self.offlineNavigation { return }
        let navSeq = sequence(for: navigation) ?? self.navigationSeq
        guard navSeq >= self.navigationSeq else { return }
        self.committedNavigationSeq = navSeq
        self.isPendingMockHTML = false
        self.lastNavigationError = nil
        self.syncMockRoutes()
        self.updateNavigationState()
        self.checkMediaPlayback()
        DinoCDPSessionManager.shared.notifyFrameNavigated(tab: self)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if self.isPendingMockHTML || navigation === self.mockNavigation {
            self.mockNavigation = navigation
            self.currentNavigation = navigation
            self.isLoading = true
            self.lastDocumentHTTPStatus = self.pendingMockStatus
            self.lastNavigationError = nil
            let targetUrl = webView.url?.absoluteString ?? self.url?.absoluteString ?? ""
            self.networkEntries.append(NetworkEntry(
                method: "GET",
                url: targetUrl,
                status: self.pendingMockStatus,
                durationMs: 0,
                type: "document",
                error: self.pendingMockStatus >= 400 ? "HTTP \(self.pendingMockStatus)" : nil,
                responseBody: self.pendingMockBody
            ))
            self.pendingMockBody = nil
            self.updateNavigationState()
            return
        }
        if self.isPendingOfflineHTML || navigation === self.offlineNavigation {
            self.offlineNavigation = navigation
            self.isPendingOfflineHTML = false
            self.isShowingOfflinePage = true
            return
        }
        let navSeq = sequence(for: navigation) ?? self.navigationSeq
        guard navSeq >= self.navigationSeq else { return }
        self.currentNavigation = navigation
        self.lastNavigationStartTime = Date()
        self.lastNavigationError = nil
        self.lastDocumentHTTPStatus = 200
        if navigation !== self.offlineNavigation {
            self.isShowingOfflinePage = false
        }
        self.isPlayingAudio = false
        self.isAudioPausedByPlayer = false

        let targetUrl = webView.url?.absoluteString ?? self.url?.absoluteString ?? ""
        let docEntry = NetworkEntry(
            method: "GET",
            url: targetUrl,
            status: 200,
            durationMs: 0,
            type: "document"
        )
        if self.networkEntries.count > 300 {
            self.networkEntries.removeFirst(50)
        }
        self.networkEntries.append(docEntry)

        DinoAgentServer.shared.broadcastEvent(name: "navigationStart", payload: [
            "tabId": self.id.uuidString,
            "url": targetUrl
        ])
        self.updateNavigationState()
    }

    private func isSupersededOrCancelled(_ error: Error, navigation: WKNavigation!) -> Bool {
        let nsErr = error as NSError
        if self.supersededByMockSeq > 0 && self.supersededByMockSeq == self.navigationSeq && navigation !== self.mockNavigation {
            return true
        }
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            return true
        }
        if let navSeq = sequence(for: navigation), navSeq < self.navigationSeq {
            return true
        }
        if let curNav = self.currentNavigation, navigation != curNav {
            return true
        }
        return false
    }

    private func handleNavigationFailure(_ error: Error, label: String) {
        allowNextFileNavigation = false
        isPendingMockHTML = false
        mockNavigation = nil
        supersededByMockSeq = 0
        isLoading = false
        lastNavigationFinishTime = Date()
        lastNavigationError = error.localizedDescription
        lastFailedNavigationSeq = navigationSeq
        if let idx = self.networkEntries.lastIndex(where: { $0.type == "document" }) {
            let old = self.networkEntries[idx]
            let elapsed = self.lastNavigationStartTime.map { Int(Date().timeIntervalSince($0) * 1000.0) } ?? old.durationMs
            self.networkEntries[idx] = NetworkEntry(
                id: old.id,
                method: old.method,
                url: old.url,
                status: 0,
                durationMs: max(0, elapsed),
                timestamp: old.timestamp,
                type: "document",
                error: error.localizedDescription
            )
        }

        if DinoOfflinePage.isOfflineError(error) {
            isShowingOfflinePage = true
            title = "uh oh! your internets broken"
            let targetURL = url ?? URL(string: "about:blank")!
            let offlineHTML = DinoOfflinePage.html(for: targetURL, error: error)
            isPendingOfflineHTML = true
            offlineNavigation = webView.loadHTMLString(offlineHTML, baseURL: targetURL)
            isPendingOfflineHTML = false
            return
        }

        title = "Error: \(error.localizedDescription)"
        DinoAgentServer.shared.broadcastEvent(name: "navigationError", payload: [
            "tabId": id.uuidString,
            "error": error.localizedDescription
        ])
        print("\(label): \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if isSupersededOrCancelled(error, navigation: navigation) {
            print("Tab Navigation failure ignored (superseded or cancelled): \(error.localizedDescription)")
            return
        }
        handleNavigationFailure(error, label: "Tab Navigation failed")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Ignore cancellations from superseded in-flight navigations so they do not wipe out allowNextFileNavigation or trigger false fallbacks
        if isSupersededOrCancelled(error, navigation: navigation) {
            print("Tab Provisional navigation failure ignored (superseded or cancelled): \(error.localizedDescription)")
            return
        }

        // Fallback for file:// URLs that WebKit actually rejects via loadFileURL (e.g. extensionless or unsupported format)
        if let currentURL = self.url, currentURL.isFileURL, self.allowNextFileNavigation, let data = try? Data(contentsOf: currentURL) {
            let ext = currentURL.pathExtension.lowercased()
            let mimeType = UTType(filenameExtension: ext)?.preferredMIMEType ?? "text/plain"
            print("Tab Provisional navigation failed on file URL with \(error.localizedDescription), falling back to data load (\(mimeType))")
            self.currentNavigation = self.webView.load(data, mimeType: mimeType, characterEncodingName: "utf-8", baseURL: currentURL)
            return
        }
        handleNavigationFailure(error, label: "Tab Provisional navigation failed")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        self.isLoading = false
        let now = Date()
        recentCrashTimestamps = recentCrashTimestamps.filter { now.timeIntervalSince($0) < 30.0 }
        recentCrashTimestamps.append(now)

        if recentCrashTimestamps.count > 3 {
            self.title = "Page Crashed (Out of Memory or GPU Failure)"
            DinoAgentServer.shared.broadcastEvent(name: "webContentCrashed", payload: [
                "tabId": self.id.uuidString,
                "error": "WebContent process terminated \(recentCrashTimestamps.count) times within 30s. Halting automatic reload."
            ])
            print("Tab WebContent process crashed repeatedly (\(recentCrashTimestamps.count)x in 30s), halting auto-reload.")
            return
        }

        print("Tab WebContent process terminated, automatically reloading (attempt \(recentCrashTimestamps.count))...")
        webView.reload()
    }

    static func matchesRoutePattern(_ urlString: String, pattern: String) -> Bool {
        guard !pattern.isEmpty, !urlString.isEmpty else { return false }
        if pattern == "*" || pattern == "**" { return true }
        if !pattern.contains("*") {
            return urlString.contains(pattern)
        }
        let parsedURL = URL(string: urlString)
        let path = parsedURL?.path ?? ""
        let pathAndQuery: String = {
            guard let parsedURL else { return path }
            if let q = parsedURL.query, !q.isEmpty { return "\(path)?\(q)" }
            return path
        }()
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*\\*", with: ".*")
            .replacingOccurrences(of: "\\*", with: ".*")
        let regexPattern = "^\(escaped)$"
        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: .caseInsensitive) else {
            return urlString.contains(pattern)
        }
        for candidate in [urlString, path, pathAndQuery] where !candidate.isEmpty {
            let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
            if regex.firstMatch(in: candidate, range: range) != nil {
                return true
            }
        }
        if !pattern.contains("://"),
           let looseRegex = try? NSRegularExpression(pattern: String(regexPattern.dropFirst()), options: .caseInsensitive) {
            let range = NSRange(urlString.startIndex..<urlString.endIndex, in: urlString)
            if looseRegex.firstMatch(in: urlString, range: range) != nil {
                return true
            }
        }
        return false
    }
}
