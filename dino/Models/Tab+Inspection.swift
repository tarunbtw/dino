//
//  Tab+Inspection.swift
//  dino
//

import SwiftUI
import WebKit
import Combine
import UniformTypeIdentifiers

extension Tab {
    func toggleMute() {
        isAudioMuted.toggle()
        let muted = isAudioMuted
        let js = """
        (function() {
            const media = document.querySelectorAll('audio, video');
            for (let i = 0; i < media.length; i++) {
                try { media[i].muted = \(muted); } catch (e) {}
            }
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func toggleMediaPlayback() {
        if isPlayingAudio {
            isAudioPausedByPlayer = true
            isPlayingAudio = false
            executeMediaControl(pause: true)
        } else {
            isAudioPausedByPlayer = false
            isPlayingAudio = true
            executeMediaControl(pause: false)
        }
    }

    func executeMediaControl(pause: Bool) {
        let js = """
        (function() {
            try {
                const yt = document.getElementById('movie_player');
                if (yt) {
                    if (\(pause) && typeof yt.pauseVideo === 'function') yt.pauseVideo();
                    else if (!\(pause) && typeof yt.playVideo === 'function') yt.playVideo();
                }
            } catch (e) {}

            const media = document.querySelectorAll('audio, video');
            for (let i = 0; i < media.length; i++) {
                const el = media[i];
                if (\(pause)) {
                    try { el.pause(); } catch(e) {}
                } else {
                    try {
                        var p = el.play();
                        if (p && typeof p.catch === 'function') p.catch(function() {});
                    } catch(e) {}
                }
            }
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func checkMediaPlayback() {
        guard !isBlank, !isInternalPage else { return }
        let js = """
        (function() {
            try {
                const elements = document.querySelectorAll('audio, video');
                for (let i = 0; i < elements.length; i++) {
                    const el = elements[i];
                    if (!el.paused && !el.ended && (el.currentTime > 0 || el.readyState >= 2)) {
                        return true;
                    }
                }
                if (document.title && document.title.includes('▶')) {
                    return true;
                }
            } catch(e) {}
            return false;
        })()
        """
        webView.evaluateJavaScript(js) { [weak self] val, _ in
            Task { @MainActor in
                if let playing = val as? Bool {
                    self?.isPlayingAudio = playing
                }
            }
        }
    }

    // MARK: - Native Print & PDF Export (⌘P)
    func printPage() {
        guard !isInternalPage else { return }
        let printInfo = NSPrintInfo.shared
        printInfo.orientation = .portrait
        printInfo.horizontalPagination = .automatic
        printInfo.verticalPagination = .automatic

        let printOperation = webView.printOperation(with: printInfo)
        if let window = webView.window {
            printOperation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            printOperation.run()
        }
    }

    // MARK: - Developer Drawer & Live Inspection
    func appendConsoleEntry(level: ConsoleEntry.Level, message: String) {
        let entry = ConsoleEntry(level: level, message: message)
        if consoleEntries.count > 600 {
            consoleEntries.removeFirst(100)
        }
        consoleEntries.append(entry)
    }

    func startElementInspector() {
        guard !isInternalPage && !isBlank else { return }
        isInspectorActive = true
        webView.evaluateJavaScript(TabScripts.startInspector, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func highlightInspectedElement() {
        guard let selector = inspectedElementInfo?.selector, !selector.isEmpty else { return }
        webView.evaluateJavaScript(TabScripts.highlightElement(selector: selector), in: nil, in: .defaultClient, completionHandler: nil)
    }

    // MARK: - Element Zapper (Hide Anything ⇧⌘H)
    func toggleElementZapper() {
        guard !isInternalPage && !isBlank else { return }
        if isZapperActive {
            stopElementZapper()
        } else {
            startElementZapper()
        }
    }

    func startElementZapper() {
        guard !isInternalPage && !isBlank else { return }
        isZapperActive = true
        NSCursor.crosshair.set()
        webView.evaluateJavaScript(TabScripts.startZapper, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func stopElementZapper() {
        isZapperActive = false
        objectWillChange.send()
        NSCursor.arrow.set()
        webView.evaluateJavaScript(TabScripts.stopZapper, in: nil, in: .defaultClient, completionHandler: nil)
    }

    /// Clears all zapped selectors for current host and restores hidden elements on the page immediately
    func unhideAllZappedElements() {
        guard let host = url?.host ?? webView.url?.host else { return }
        ZapperStore.shared.clearSelectors(for: host)
        webView.evaluateJavaScript("document.getElementById('dino-zapped-rules')?.remove()", in: nil, in: .defaultClient, completionHandler: nil)
    }

    // MARK: - Reading Mode (⇧⌘R)
    func toggleReaderMode() {
        if isReaderModeActive {
            withAnimation(.easeInOut(duration: 0.18)) {
                self.isReaderModeActive = false
                self.readerArticle = nil
            }
            return
        }
        guard !isInternalPage && !isBlank else { return }

        webView.evaluateJavaScript(TabScripts.extractReaderArticle) { [weak self] result, error in
            guard let self = self, let dict = result as? [String: Any] else { return }
            let title = dict["title"] as? String ?? self.title
            let byline = dict["byline"] as? String ?? ""
            let siteName = dict["siteName"] as? String ?? (self.url?.host ?? "")
            let paragraphs = dict["paragraphs"] as? [String] ?? []
            let wordCount = dict["wordCount"] as? Int ?? 0
            let readingTime = dict["readingTime"] as? Int ?? 1

            guard !paragraphs.isEmpty else { return }

            self.readerArticle = ReaderArticle(
                title: title,
                byline: byline,
                siteName: siteName,
                paragraphs: paragraphs,
                wordCount: wordCount,
                readingTimeMinutes: readingTime,
                url: self.url
            )
            withAnimation(.easeInOut(duration: 0.18)) {
                self.isReaderModeActive = true
            }
        }
    }

    // MARK: - Picture-in-Picture (Floating Video ⇧⌘P)
    func togglePictureInPicture() {
        let js = """
        (function() {
            const v = document.querySelector('video');
            if (!v) return false;
            if (document.pictureInPictureElement) {
                document.exitPictureInPicture();
                return false;
            } else if (v.requestPictureInPicture) {
                v.requestPictureInPicture();
                return true;
            } else if (v.webkitSetPresentationMode) {
                const current = v.webkitPresentationMode;
                v.webkitSetPresentationMode(current === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
                return true;
            }
            return false;
        })()
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }


    // MARK: - KVO Observers
    func setupObservers() {
        observers.append(webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            guard let self else { return }
            let newTitle = wv.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task { @MainActor [weak self] in
                guard let self, !self.isInternalPage else { return }
                if !newTitle.isEmpty {
                    self.title = newTitle
                } else if let url = self.url ?? self.webView.url,
                          (url.scheme == ExtensionManager.scheme || url.scheme == "webkit-extension"),
                          let host = url.host,
                          let ext = ExtensionManager.shared.installed.first(where: { $0.id == host }) {
                    self.title = ext.name
                } else {
                    self.title = self.url?.host ?? "New Tab"
                }
                ExtensionManager.shared.tabDidChange(self, properties: [.title])

                // Real-time title-based media playback observation (e.g. YouTube "▶ Title")
                if newTitle.contains("▶") {
                    self.isPlayingAudio = true
                    self.isAudioPausedByPlayer = false
                } else if self.isPlayingAudio {
                    self.checkMediaPlayback()
                }
            }
        })

        observers.append(webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            guard let self else { return }
            let newURL = wv.url
            Task { @MainActor [weak self] in
                guard let self, !self.isInternalPage else { return }
                if let newURL = newURL {
                    self.url = newURL
                    self.isBlank = (newURL.absoluteString == "about:blank")
                    self.fetchFavicon(for: newURL)
                } else if self.url == nil {
                    self.isBlank = true
                }
                self.updateNavigationState()
                ExtensionManager.shared.tabDidChange(self, properties: [.URL])
            }
        })

        observers.append(webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            guard let self else { return }
            let loading = wv.isLoading
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isLoading = loading
                if !loading {
                    self.lastNavigationFinishTime = Date()
                } else {
                    self.lastNavigationStartTime = Date()
                }
                ExtensionManager.shared.tabDidChange(self, properties: [.loading])
            }
        })

        observers.append(webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            guard let self else { return }
            let progress = wv.estimatedProgress
            Task { @MainActor [weak self] in
                self?.estimatedProgress = progress
            }
        })

        observers.append(webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
            guard let self else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self.updateNavigationState()
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.updateNavigationState()
                }
            }
        })

        observers.append(webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, _ in
            guard let self else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self.updateNavigationState()
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.updateNavigationState()
                }
            }
        })
    }

    // MARK: - Favicon Fetching
    func fetchFavicon(for url: URL) {
        guard url.scheme == "http" || url.scheme == "https", let host = url.host, !host.isEmpty else {
            self.favicon = nil
            return
        }

        if let cached = FaviconService.shared.cachedFavicon(for: host) {
            self.favicon = cached
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let image = await FaviconService.shared.loadFavicon(for: url) {
                if self.url?.host == host || self.webView.url?.host == host {
                    self.favicon = image
                }
            }
        }
    }
}
