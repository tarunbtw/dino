//
//  WebKitPool.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import WebKit
import Network

/// Manages WebKit resources, configurations, and extension-readiness.
enum WebKitPool {
    /// Standard user-agent matching the system Safari version to prevent Google CAPTCHAs and compatibility warnings.
    static let customUserAgent: String = {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let safariVer = osVersion >= 26 ? "\(osVersion).0" : "\(osVersion + 3).0"
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVer) Safari/605.1.15"
    }()

    /// Creates a standardized WKWebViewConfiguration.
    /// Ready for WebExtensions (WKWebExtensionController) and custom user scripts.
    @MainActor
    static func makeConfiguration(profile: DinoProfileType? = nil, isIncognito: Bool = false) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        let effectiveProfile = profile ?? DinoProfileManager.defaultProfile
        if isIncognito {
            config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        } else {
            config.websiteDataStore = DinoProfileManager.websiteDataStore(for: effectiveProfile)
        }

        if let proxyStr = DinoHeadlessManager.shared.proxyURLString,
           let proxyURL = URL(string: proxyStr),
           let host = proxyURL.host {
            let port = UInt16(proxyURL.port ?? (proxyURL.scheme?.lowercased() == "socks5" ? 1080 : 8080))
            let endpoint = NWEndpoint.hostPort(host: .init(host), port: .init(integerLiteral: port))
            let proxyConfig: ProxyConfiguration
            if proxyURL.scheme?.lowercased() == "socks5" {
                proxyConfig = ProxyConfiguration(socksv5Proxy: endpoint)
            } else {
                proxyConfig = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
            }
            config.websiteDataStore.proxyConfigurations = [proxyConfig]
        }
        if ExtensionManager.shared.store != nil {
            ExtensionManager.shared.attach(config)
        }
        
        // Enable modern web preferences with full desktop mode
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        prefs.preferredContentMode = .desktop
        config.defaultWebpagePreferences = prefs
        
        // Developer extras for Web Inspector
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        // Throttle background tabs natively while keeping WebContent responsive to automation
        config.preferences.inactiveSchedulingPolicy = .throttle
        // Enable HTML5 video fullscreen expansion
        config.preferences.isElementFullscreenEnabled = true
        // Automatically upgrade known hosts to HTTPS
        config.upgradeKnownHostsToHTTPS = true
        
        // Use the configuration's userContentController directly so WebExtensions stay bound
        let ucc = config.userContentController
        
        // Suppress horizontal elastic overscroll bounce
        let globalFixes = """
        (function() {
            const s = document.createElement('style');
            s.id = 'dino-viewport-fixes';
            s.textContent = `
                html, body {
                    overscroll-behavior-x: none !important;
                }
            `;
            if (document.head) {
                document.head.appendChild(s);
            } else {
                document.addEventListener('DOMContentLoaded', () => {
                    if (document.head && !document.getElementById('dino-viewport-fixes')) {
                        document.head.appendChild(s);
                    }
                });
            }
        })();
        """
        let userScript = WKUserScript(source: globalFixes, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        ucc.addUserScript(userScript)

        // Dino Stealth & Anti-Bot Engine Script
        // Injected at .atDocumentStart across all frames (including challenge iframes)
        let stealthScript = """
        (function() {
            if (window.__dino_stealth_hooked) return;
            window.__dino_stealth_hooked = true;

            // 1. Mask navigator.webdriver (returns undefined instead of true)
            try {
                Object.defineProperty(navigator, 'webdriver', {
                    get: function() { return undefined; },
                    configurable: true,
                    enumerable: true
                });
            } catch(e) {}

            // 2. Mock authentic Safari plugins & mimeTypes
            try {
                const fakePlugins = [
                    { name: "WebKit built-in PDF", filename: "internal-pdf-viewer", description: "Portable Document Format" }
                ];
                Object.defineProperty(navigator, 'plugins', {
                    get: function() { return fakePlugins; },
                    configurable: true
                });
                Object.defineProperty(navigator, 'mimeTypes', {
                    get: function() {
                        return [{ type: "application/pdf", suffixes: "pdf", description: "Portable Document Format", enabledPlugin: fakePlugins[0] }];
                    },
                    configurable: true
                });
            } catch(e) {}

            // 2b. Mock authentic navigator.languages
            try {
                Object.defineProperty(navigator, 'languages', {
                    get: function() { return ['en-US', 'en']; },
                    configurable: true
                });
            } catch(e) {}

            // 2c. Spoof permissions API query for notifications
            try {
                if (navigator.permissions && navigator.permissions.query) {
                    const origQuery = navigator.permissions.query.bind(navigator.permissions);
                    navigator.permissions.query = function(param) {
                        if (param && param.name === 'notifications') {
                            return Promise.resolve({ state: 'prompt', onchange: null });
                        }
                        return origQuery(param);
                    };
                }
            } catch(e) {}

            // 2d. Authentic Retina screen dimension attributes in headless environments
            try {
                if (window.screen) {
                    if (window.screen.width === 0 || window.screen.width === 1024) {
                        Object.defineProperty(window.screen, 'width', { get: () => 1512, configurable: true });
                        Object.defineProperty(window.screen, 'height', { get: () => 982, configurable: true });
                        Object.defineProperty(window.screen, 'availWidth', { get: () => 1512, configurable: true });
                        Object.defineProperty(window.screen, 'availHeight', { get: () => 944, configurable: true });
                    }
                    Object.defineProperty(window.screen, 'colorDepth', { get: () => 24, configurable: true });
                    Object.defineProperty(window.screen, 'pixelDepth', { get: () => 24, configurable: true });
                }
            } catch(e) {}

            // 3. Synthetic window.chrome runtime & client hints for Google Workspace compatibility
            try {
                if (!window.chrome) {
                    window.chrome = {
                        runtime: { id: "dino-runtime", connect: function() {}, sendMessage: function() {} },
                        app: { isInstalled: false, InstallState: { DISABLED: "disabled" } }
                    };
                }
                if (!navigator.userAgentData) {
                    navigator.userAgentData = {
                        brands: [
                            { brand: "Chromium", version: "131" },
                            { brand: "Google Chrome", version: "131" },
                            { brand: "Not_A Brand", version: "24" }
                        ],
                        mobile: false,
                        platform: "macOS"
                    };
                }
            } catch(e) {}

            // 4. WebGL Vendor & Renderer Hardware Mask (Apple Silicon GPU)
            try {
                function maskWebGL(proto) {
                    if (!proto || !proto.getParameter) return;
                    const origGetParam = proto.getParameter;
                    proto.getParameter = function(param) {
                        if (param === 37445) return "Apple Inc."; // UNMASKED_VENDOR_WEBGL
                        if (param === 37446) return "Apple M3 Max"; // UNMASKED_RENDERER_WEBGL
                        return origGetParam.apply(this, arguments);
                    };
                    try {
                        Object.defineProperty(proto.getParameter, 'name', { value: 'getParameter', configurable: true });
                    } catch(e) {}
                }
                if (typeof WebGLRenderingContext !== 'undefined') maskWebGL(WebGLRenderingContext.prototype);
                if (typeof WebGL2RenderingContext !== 'undefined') maskWebGL(WebGL2RenderingContext.prototype);
            } catch(e) {}
        })();
        """
        ucc.addUserScript(WKUserScript(source: stealthScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))

        // Capture console output for Dino DevX Console
        let consoleInterceptor = """
        (function() {
            if (window.__dino_console_hooked) return;
            window.__dino_console_hooked = true;
            const origLog = console.log;
            const origWarn = console.warn;
            const origError = console.error;
            function send(lvl, args) {
                try {
                    const str = Array.from(args).map(a => {
                        if (typeof a === 'object') {
                            try { return JSON.stringify(a); } catch(e) { return String(a); }
                        }
                        return String(a);
                    }).join(' ');
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dinoConsole) {
                        window.webkit.messageHandlers.dinoConsole.postMessage({ level: lvl, message: str });
                    }
                } catch(e) {}
            }
            function maskNative(fn, name) {
                try {
                    Object.defineProperty(fn, 'name', { value: name, configurable: true });
                    Object.defineProperty(fn, 'toString', {
                        value: function() { return 'function ' + name + '() { [native code] }'; },
                        configurable: true
                    });
                } catch(e) {}
            }
            console.log = function(...args) { origLog.apply(console, args); send('log', args); };
            console.warn = function(...args) { origWarn.apply(console, args); send('warn', args); };
            console.error = function(...args) { origError.apply(console, args); send('error', args); };
            maskNative(console.log, 'log');
            maskNative(console.warn, 'warn');
            maskNative(console.error, 'error');
        })();
        """
        ucc.addUserScript(WKUserScript(source: consoleInterceptor, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        ucc.addUserScript(WKUserScript(source: consoleInterceptor, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))

        // Capture fetch and XMLHttpRequest network activity for Dino DevX Network Tab
        let networkInterceptor = """
        (function() {
            if (window.__dino_network_hooked) return;
            window.__dino_network_hooked = true;
            window.__dino_inflight_count = 0;
            window.__dino_last_network_activity = performance.now();

            function maskNative(fn, name) {
                try {
                    Object.defineProperty(fn, 'name', { value: name, configurable: true });
                    Object.defineProperty(fn, 'toString', {
                        value: function() { return 'function ' + name + '() { [native code] }'; },
                        configurable: true
                    });
                } catch(e) {}
            }

            function sendNet(entry) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dinoNetwork) {
                        window.webkit.messageHandlers.dinoNetwork.postMessage(entry);
                    }
                } catch(e) {}
            }

            function matchesUrl(pattern, targetUrl, exact) {
                if (!pattern || !targetUrl) return false;
                if (pattern === '*' || pattern === '**') return true;
                if (exact) {
                    if (pattern === targetUrl) return true;
                    try {
                        var tu = new URL(targetUrl, window.location.href).href;
                        var pu = new URL(pattern, window.location.href).href;
                        return tu === pu;
                    } catch(e) { return false; }
                }
                if (pattern === targetUrl || targetUrl.indexOf(pattern) !== -1) return true;
                try {
                    var puResolved = new URL(pattern, window.location.href).href;
                    if (targetUrl === puResolved || targetUrl.indexOf(puResolved) !== -1) return true;
                } catch(e) {}

                var tuHref = targetUrl;
                var tuPath = '';
                var tuSearch = '';
                try {
                    var parsed = new URL(targetUrl, window.location.href);
                    tuHref = parsed.href;
                    tuPath = parsed.pathname;
                    tuSearch = parsed.search || '';
                    if (tuPath === pattern || (tuPath + tuSearch) === pattern) return true;
                } catch(e) {}

                if (pattern.indexOf('*') !== -1) {
                    var reStr = '^';
                    for (var i = 0; i < pattern.length; i++) {
                        var c = pattern.charAt(i);
                        if (c === '*') {
                            if (pattern.charAt(i + 1) === '*') i++;
                            reStr += '.*';
                        } else if ('.+?^${}()|[]\\\\'.indexOf(c) !== -1) {
                            reStr += '\\\\' + c;
                        } else {
                            reStr += c;
                        }
                    }
                    reStr += '$';
                    try {
                        var rx = new RegExp(reStr, 'i');
                        if (rx.test(targetUrl) || rx.test(tuHref)) return true;
                        if (tuPath && rx.test(tuPath)) return true;
                        if (tuPath && rx.test(tuPath + tuSearch)) return true;
                        if (rx.test(targetUrl.split('?')[0])) return true;
                        if (pattern.indexOf('://') === -1) {
                            var looseRx = new RegExp(reStr.replace(/^\\^/, ''), 'i');
                            if (looseRx.test(targetUrl) || (tuPath && looseRx.test(tuPath))) return true;
                        }
                    } catch(e) {}
                }

                return false;
            }

            // Hook window.fetch
            const origFetch = window.fetch;
            if (origFetch) {
                window.fetch = async function(...args) {
                    const startTime = performance.now();
                    window.__dino_inflight_count = (window.__dino_inflight_count || 0) + 1;
                    window.__dino_last_network_activity = performance.now();
                    let method = 'GET';
                    let url = '';
                    try {
                        if (typeof args[0] === 'string') {
                            url = args[0];
                        } else if (args[0] && args[0].url) {
                            url = args[0].url;
                            if (args[0].method) method = String(args[0].method).toUpperCase();
                        }
                        if (args[1] && args[1].method) {
                            method = String(args[1].method).toUpperCase();
                        }
                    } catch(e) {}
                    let resolvedUrl = url;
                    try {
                        resolvedUrl = new URL(url, window.location.href).href;
                    } catch(e) {}

                    try {
                        if (window.__dino_mock_routes && window.__dino_mock_routes.length) {
                            const matched = window.__dino_mock_routes.find(m => {
                                if (!m || !m.url) return false;
                                if (m.method && m.method.toUpperCase() !== method) return false;
                                return matchesUrl(m.url, resolvedUrl, m.exact) || matchesUrl(m.url, url, m.exact);
                            });
                            if (matched) {
                                if (matched.block) {
                                    const duration = Math.round(performance.now() - startTime);
                                    sendNet({
                                        method: method,
                                        url: url,
                                        status: 0,
                                        duration: duration,
                                        type: 'fetch (blocked)',
                                        isError: true,
                                        error: 'Blocked by client'
                                    });
                                    const blockErr = new TypeError('Failed to fetch (blocked by client)');
                                    blockErr.__dinoLogged = true;
                                    throw blockErr;
                                }
                                const mockStatus = matched.status || 200;
                                const rawBody = matched.responseBody !== undefined ? matched.responseBody : (matched.body !== undefined ? matched.body : '');
                                const mockBody = (typeof rawBody === 'object' && rawBody !== null) ? JSON.stringify(rawBody) : String(rawBody);
                                const defaultContentType = (typeof rawBody === 'object' && rawBody !== null) ? 'application/json' : 'text/plain';
                                const mockHeaders = new Headers(matched.headers || { 'content-type': matched.contentType || defaultContentType });
                                const duration = Math.round(performance.now() - startTime);
                                sendNet({
                                    method: method,
                                    url: url,
                                    status: mockStatus,
                                    duration: duration,
                                    type: 'fetch (mocked)',
                                    body: mockBody.length <= 65536 ? mockBody : (mockBody.slice(0, 65536) + '... [truncated]')
                                });
                                return new Response(mockBody, {
                                    status: mockStatus,
                                    statusText: (mockStatus >= 200 && mockStatus < 300) ? 'OK' : 'Mock Response',
                                    headers: mockHeaders
                                });
                            }
                        }

                        let res = await origFetch.apply(this, args);
                        const duration = Math.round(performance.now() - startTime);
                        let bodyText = null;
                        try {
                            const cType = ((res.headers && res.headers.get('content-type')) || '').toLowerCase();
                            const cLen = Number(res.headers && res.headers.get('content-length') || 0);
                            const isStream = cType.includes('text/event-stream') || cLen > 65536;
                            if (!isStream && (cType.includes('json') || cType.includes('text') || cType.includes('xml') || cType.includes('javascript'))) {
                                const cloned = res.clone();
                                const txt = await cloned.text();
                                bodyText = txt.length <= 65536 ? txt : (txt.slice(0, 65536) + '... [truncated]');
                            }
                        } catch(e) {}
                        sendNet({
                            method: method,
                            url: url || (res ? res.url : ''),
                            status: res ? res.status : 200,
                            duration: duration,
                            type: 'fetch',
                            body: bodyText
                        });
                        return res;
                    } catch(err) {
                        if (!err || !err.__dinoLogged) {
                            const duration = Math.round(performance.now() - startTime);
                            sendNet({
                                method: method,
                                url: url,
                                status: 0,
                                duration: duration,
                                type: 'fetch',
                                error: err ? err.message : 'Network error'
                            });
                        }
                        throw err;
                    } finally {
                        window.__dino_inflight_count = Math.max(0, (window.__dino_inflight_count || 1) - 1);
                        window.__dino_last_network_activity = performance.now();
                    }
                };
                maskNative(window.fetch, 'fetch');
            }

            // Hook XMLHttpRequest
            const origOpen = XMLHttpRequest.prototype.open;
            const origSend = XMLHttpRequest.prototype.send;
            XMLHttpRequest.prototype.open = function(method, url, ...rest) {
                this.__dino_method = (method || 'GET').toUpperCase();
                this.__dino_url = url;
                try {
                    this.__dino_resolved_url = new URL(url, window.location.href).href;
                } catch(e) {
                    this.__dino_resolved_url = url;
                }
                return origOpen.apply(this, [method, url, ...rest]);
            };
            XMLHttpRequest.prototype.send = function(...args) {
                const startTime = performance.now();
                window.__dino_inflight_count = (window.__dino_inflight_count || 0) + 1;
                window.__dino_last_network_activity = performance.now();
                const xhr = this;

                if (window.__dino_mock_routes && window.__dino_mock_routes.length) {
                    const reqUrl = this.__dino_url || '';
                    const reqResolvedUrl = this.__dino_resolved_url || reqUrl;
                    const reqMethod = this.__dino_method || 'GET';
                    const matched = window.__dino_mock_routes.find(m => {
                        if (!m || !m.url) return false;
                        if (m.method && m.method.toUpperCase() !== reqMethod) return false;
                        return matchesUrl(m.url, reqResolvedUrl, m.exact) || matchesUrl(m.url, reqUrl, m.exact);
                    });
                    if (matched) {
                        if (matched.block) {
                            const duration = Math.round(performance.now() - startTime);
                            sendNet({
                                method: reqMethod,
                                url: reqUrl,
                                status: 0,
                                duration: duration,
                                type: 'xhr (blocked)',
                                isError: true,
                                error: 'Blocked by client'
                            });
                            Object.defineProperty(xhr, 'readyState', { value: 4, configurable: true });
                            Object.defineProperty(xhr, 'status', { value: 0, configurable: true });
                            Object.defineProperty(xhr, 'statusText', { value: 'Blocked', configurable: true });
                            setTimeout(() => {
                                window.__dino_inflight_count = Math.max(0, (window.__dino_inflight_count || 1) - 1);
                                window.__dino_last_network_activity = performance.now();
                                xhr.dispatchEvent(new Event('readystatechange'));
                                xhr.dispatchEvent(new ProgressEvent('error'));
                                xhr.dispatchEvent(new ProgressEvent('loadend'));
                            }, 1);
                            return;
                        }
                        const mockStatus = matched.status || 200;
                        const rawBody = matched.responseBody !== undefined ? matched.responseBody : (matched.body !== undefined ? matched.body : '');
                        const mockBody = (typeof rawBody === 'object' && rawBody !== null) ? JSON.stringify(rawBody) : String(rawBody);
                        const duration = Math.round(performance.now() - startTime);
                        sendNet({
                            method: reqMethod,
                            url: reqUrl,
                            status: mockStatus,
                            duration: duration,
                            type: 'xhr (mocked)',
                            body: mockBody.length <= 65536 ? mockBody : (mockBody.slice(0, 65536) + '... [truncated]')
                        });
                        Object.defineProperty(xhr, 'readyState', { value: 4, configurable: true });
                        Object.defineProperty(xhr, 'status', { value: mockStatus, configurable: true });
                        Object.defineProperty(xhr, 'statusText', { value: 'OK', configurable: true });
                        Object.defineProperty(xhr, 'responseText', { value: mockBody, configurable: true });
                        Object.defineProperty(xhr, 'response', { value: mockBody, configurable: true });
                        setTimeout(() => {
                            window.__dino_inflight_count = Math.max(0, (window.__dino_inflight_count || 1) - 1);
                            window.__dino_last_network_activity = performance.now();
                            xhr.dispatchEvent(new Event('readystatechange'));
                            xhr.dispatchEvent(new Event('load'));
                            xhr.dispatchEvent(new Event('loadend'));
                        }, 1);
                        return;
                    }
                }

                this.addEventListener('loadend', function() {
                    window.__dino_inflight_count = Math.max(0, (window.__dino_inflight_count || 1) - 1);
                    window.__dino_last_network_activity = performance.now();
                    const duration = Math.round(performance.now() - startTime);
                    let bodyText = null;
                    try {
                        const cType = xhr.getResponseHeader('content-type') || '';
                        if (cType.includes('json') || cType.includes('text') || cType.includes('xml')) {
                            const txt = xhr.responseText;
                            if (txt) {
                                bodyText = txt.length <= 65536 ? txt : (txt.slice(0, 65536) + '... [truncated]');
                            }
                        }
                    } catch(e) {}
                    sendNet({
                        method: xhr.__dino_method || 'GET',
                        url: xhr.__dino_url || '',
                        status: xhr.status || 0,
                        duration: duration,
                        type: 'xhr',
                        body: bodyText
                    });
                }, { once: true });
                return origSend.apply(this, args);
            };
            maskNative(XMLHttpRequest.prototype.open, 'open');
            maskNative(XMLHttpRequest.prototype.send, 'send');
        })();
        """
        ucc.addUserScript(WKUserScript(source: networkInterceptor, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        ucc.addUserScript(WKUserScript(source: networkInterceptor, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))

        // Dino Sub-Frame Script: Pierces cross-origin iframes (Stripe, OAuth, reCAPTCHA, embeds)
        // Injected with forMainFrameOnly: false at document start so nested execution contexts are captured immediately.
        let framePiercerScript = """
        (function() {
            if (window.__dino_frame_injected) return;
            window.__dino_frame_injected = true;

            // Only run agent message listener and element scanner inside subframes (window !== window.top)
            if (window !== window.top) {
                function scanFrameElements() {
                    var list = [];
                    var sel = 'a, button, input, textarea, select, details, summary, h1, h2, h3, h4, h5, h6, img, li, p, td, th, pre, code, blockquote, canvas, [draggable], [ondragstart], [ondrop], [id*="hit"], [id*="drag"], [id*="drop"], [class*="drag"], [class*="drop"], [class*="dropzone"], [role="button"], [role="link"], [role="checkbox"], [role="radio"], [role="combobox"], [role="menuitem"], [role="tab"], [role="switch"], [role="option"], [role="heading"], [role="listitem"], [role="status"], [role="alert"], [role="cell"], [tabindex]:not([tabindex="-1"]), [contenteditable="true"]';
                    try {
                        var found = document.querySelectorAll(sel);
                        var seenFrameIds = {};
                        var maxExisting = 0;
                        var allTagged = document.querySelectorAll('[data-dino-id]');
                        for (var ti = 0; ti < allTagged.length; ti++) {
                            var ex = allTagged[ti].getAttribute('data-dino-id');
                            if (ex && ex.indexOf('e') === 0) {
                                var exN = parseInt(ex.substring(1), 10);
                                if (!isNaN(exN) && exN > maxExisting) maxExisting = exN;
                            }
                        }
                        var counter = maxExisting + 1;
                        for (var i = 0; i < found.length; i++) {
                            var el = found[i];
                            var rect = el.getBoundingClientRect();
                            if (rect.width <= 0 || rect.height <= 0) continue;
                            var style = window.getComputedStyle(el);
                            if (style.display === 'none' || style.visibility === 'hidden') continue;

                            var id = el.getAttribute('data-dino-id');
                            if (!id || seenFrameIds[id]) {
                                id = 'e' + (counter++);
                            }
                            seenFrameIds[id] = true;
                            el.setAttribute('data-dino-id', id);
                            var tag = el.tagName.toLowerCase();
                            var domId = el.id ? String(el.id).trim() : null;
                            var text = (el.getAttribute('aria-label') || el.placeholder || el.innerText || el.textContent || '').trim().replace(/\\s+/g, ' ').substring(0, 120);
                            if (!text && (tag === 'input' || tag === 'select' || tag === 'textarea')) {
                                if (el.id) {
                                    var lbl = document.querySelector('label[for="' + el.id + '"]');
                                    if (lbl) text = (lbl.innerText || lbl.textContent || '').trim();
                                }
                                if (!text && el.closest) {
                                    var parentLbl = el.closest('label');
                                    if (parentLbl) {
                                        var cloned = parentLbl.cloneNode(true);
                                        var chInputs = cloned.querySelectorAll('input, select, textarea');
                                        for (var ci = 0; ci < chInputs.length; ci++) chInputs[ci].remove();
                                        text = (cloned.innerText || cloned.textContent || '').trim();
                                    }
                                }
                            }
                            if (!text && (tag === 'canvas' || el.draggable === true || el.id === 'hit')) {
                                text = domId ? ('#' + domId) : (tag === 'canvas' ? 'canvas' : '');
                            }
                            var rawType = (el.type || el.getAttribute('type') || '').toLowerCase();
                            var rawHint = ((el.name || '') + ' ' + (el.id || '') + ' ' + (el.autocomplete || '')).toLowerCase();
                            var isSensField = (rawType === 'password' || /password|passwd|passcode|cvv|cvc|ssn/.test(rawHint));
                            var val = (!isSensField && (tag === 'input' || tag === 'textarea' || tag === 'select')) ? String(el.value || '').substring(0, 50) : null;
                            if (isSensField) {
                                text = (el.getAttribute('aria-label') || el.placeholder || '').trim().substring(0, 120);
                            }
                            var isChecked = Boolean(
                                el.checked ||
                                el.getAttribute('aria-checked') === 'true' ||
                                (el.querySelector && el.querySelector('input') && (el.querySelector('input').checked || el.querySelector('input').getAttribute('aria-checked') === 'true'))
                            );
                            
                            list.push({
                                id: id,
                                tag: tag,
                                domId: domId,
                                role: el.getAttribute('role') || tag,
                                text: text,
                                value: val,
                                type: rawType || null,
                                checked: isChecked,
                                disabled: Boolean(el.disabled || el.getAttribute('aria-disabled') === 'true'),
                                selected: Boolean(el.selected || el.getAttribute('aria-selected') === 'true'),
                                readOnly: Boolean(el.readOnly || el.getAttribute('aria-readonly') === 'true'),
                                bounds: {
                                    x: Math.round(rect.left),
                                    y: Math.round(rect.top),
                                    width: Math.round(rect.width),
                                    height: Math.round(rect.height)
                                }
                            });
                        }
                    } catch(e) {}

                    // Fallback for raw text, JSON, or minimal bodies rendered in navigated subframes
                    if (list.length === 0 && document.body) {
                        try {
                            var bText = (document.body.innerText || document.body.textContent || '').trim().replace(/\\s+/g, ' ').substring(0, 200);
                            if (bText.length > 0) {
                                var br = document.body.getBoundingClientRect();
                                list.push({
                                    id: 'e1',
                                    tag: 'body',
                                    role: 'document',
                                    text: bText,
                                    value: null,
                                    type: null,
                                    checked: false,
                                    disabled: false,
                                    selected: false,
                                    readOnly: false,
                                    bounds: {
                                        x: Math.max(0, Math.round(br.left)),
                                        y: Math.max(0, Math.round(br.top)),
                                        width: Math.max(20, Math.round(br.width || window.innerWidth)),
                                        height: Math.max(20, Math.round(br.height || window.innerHeight))
                                    }
                                });
                            }
                        } catch(e) {}
                    }
                    return list;
                }

                function reportToTop(assignedId, offsetX, offsetY) {
                    try {
                        var fid = assignedId || window.__dino_frame_id || null;
                        var elements = scanFrameElements();
                        var nonce = window.__dino_bridge_nonce || '';
                        var payload = {
                            type: '__dino_frame_report',
                            __nonce: nonce,
                            frameId: fid,
                            offsetX: offsetX || 0,
                            offsetY: offsetY || 0,
                            url: window.location.href,
                            title: document.title || '',
                            elements: elements
                        };
                        try { window.top.postMessage(payload, '*'); } catch(e) {}
                        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dinoFrameBridge) {
                            try {
                                window.webkit.messageHandlers.dinoFrameBridge.postMessage({
                                    frameId: fid,
                                    offsetX: offsetX || 0,
                                    offsetY: offsetY || 0,
                                    url: window.location.href,
                                    title: document.title || '',
                                    elementCount: elements.length,
                                    elements: elements
                                });
                            } catch(e) {}
                        }
                        return payload;
                    } catch(e) {
                        return { type: '__dino_frame_report', frameId: assignedId, url: '', title: '', elements: [] };
                    }
                }

                // Listen for scan requests and action execution dispatched from top frame or parent frame
                window.addEventListener('message', function(e) {
                    if (!e.data || typeof e.data !== 'object') return;
                    if ((e.source !== window.top && e.source !== window.parent) || !window.__dino_bridge_nonce || e.data.__nonce !== window.__dino_bridge_nonce) return;
                    if (e.data.type === '__dino_frame_request_scan') {
                        if (e.data.frameId) {
                            window.__dino_frame_id = e.data.frameId;
                        }
                        var fid = e.data.frameId || window.__dino_frame_id || null;
                        var curOffsetX = e.data.offsetX || 0;
                        var curOffsetY = e.data.offsetY || 0;
                        var rep = reportToTop(fid, curOffsetX, curOffsetY);
                        var nestedChannelsPending = 0;
                        function finishScanReply() {
                            if (e.ports && e.ports[0]) {
                                try { e.ports[0].postMessage({ success: true, count: rep.elements.length, frameId: fid, report: rep }); } catch(err) {}
                            }
                        }
                        try {
                            var nested = document.querySelectorAll('iframe, frame');
                            var nVisibleIdx = 0;
                            for (var ni = 0; ni < nested.length; ni++) {
                                var nIfr = nested[ni];
                                var nRect = nIfr.getBoundingClientRect();
                                if (nRect.width <= 5 || nRect.height <= 5) continue;
                                var nStyle = window.getComputedStyle(nIfr);
                                if (nStyle.display === 'none' || nStyle.visibility === 'hidden') continue;
                                nVisibleIdx++;
                                var childFid = (fid || 'f1') + '.' + nVisibleIdx;
                                try {
                                    var childCh = new MessageChannel();
                                    nestedChannelsPending++;
                                    childCh.port1.onmessage = function() {
                                        nestedChannelsPending--;
                                        if (nestedChannelsPending === 0) {
                                            clearTimeout(nestedWaitTimer);
                                            finishScanReply();
                                        }
                                    };
                                    nIfr.contentWindow.postMessage({
                                        type: '__dino_frame_request_scan',
                                        __nonce: window.__dino_bridge_nonce || '',
                                        frameId: childFid,
                                        offsetX: curOffsetX + nRect.left,
                                        offsetY: curOffsetY + nRect.top
                                    }, '*', [childCh.port2]);
                                } catch(nErr) {
                                    if (nestedChannelsPending > 0) nestedChannelsPending--;
                                }
                            }
                        } catch(nOuterErr) {}
                        if (nestedChannelsPending === 0) {
                            finishScanReply();
                        } else {
                            var nestedWaitTimer = setTimeout(function() {
                                if (nestedChannelsPending > 0) {
                                    nestedChannelsPending = 0;
                                    finishScanReply();
                                }
                            }, 120);
                        }
                    } else if (e.data.type === '__dino_frame_action') {
                        var targetId = e.data.target;
                        var actionObj = e.data.action || {};
                        var act = (actionObj.action || actionObj.type || 'click').toLowerCase();
                        var targetEl = document.querySelector('[data-dino-id="' + (typeof CSS !== 'undefined' && CSS.escape ? CSS.escape(targetId) : targetId) + '"]') || document.getElementById(targetId);
                        function replyActionResult(res) {
                            var msg = {
                                type: '__dino_frame_action_result',
                                __nonce: window.__dino_bridge_nonce || '',
                                actionId: e.data.actionId,
                                result: res
                            };
                            if (e.ports && e.ports[0]) {
                                try { e.ports[0].postMessage(msg); return; } catch(err) {}
                            }
                            try { e.source.postMessage(msg, '*'); } catch(err) {}
                        }
                        if (!targetEl) {
                            replyActionResult({ success: false, code: 'ELEMENT_NOT_FOUND', message: 'Element ' + targetId + ' not found in frame' });
                            return;
                        }
                        try { targetEl.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch(err) {}
                        if (act === 'click') {
                            try { targetEl.focus(); } catch(err) {}
                            targetEl.click();
                            if (targetEl.tagName !== 'INPUT') {
                                var innerInput = targetEl.querySelector ? targetEl.querySelector('input') : null;
                                if (innerInput) {
                                    try { innerInput.focus(); } catch(err) {}
                                    innerInput.click();
                                }
                            }
                            var isLink = (targetEl.tagName === 'A' || Boolean(targetEl.closest && targetEl.closest('a')));
                            if (!isLink) {
                                reportToTop(window.__dino_frame_id);
                            }
                        } else if (act === 'type') {
                            try { targetEl.focus(); } catch(err) {}
                            targetEl.value = actionObj.text || '';
                            targetEl.dispatchEvent(new Event('input', { bubbles: true }));
                            targetEl.dispatchEvent(new Event('change', { bubbles: true }));
                            if (actionObj.submit) {
                                targetEl.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
                                targetEl.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true }));
                            }
                            reportToTop(window.__dino_frame_id);
                        } else if (act === 'hover') {
                            var rH = targetEl.getBoundingClientRect ? targetEl.getBoundingClientRect() : { left: 0, top: 0, width: 0, height: 0 };
                            var cxH = Math.round(rH.left + (rH.width ? rH.width / 2 : 0));
                            var cyH = Math.round(rH.top + (rH.height ? rH.height / 2 : 0));
                            var pH = { bubbles: true, cancelable: true, view: window, clientX: cxH, clientY: cyH, screenX: cxH, screenY: cyH, pointerId: 1, pointerType: 'mouse', isPrimary: true };
                            var eH = { bubbles: false, cancelable: false, view: window, clientX: cxH, clientY: cyH, screenX: cxH, screenY: cyH, pointerId: 1, pointerType: 'mouse', isPrimary: true };
                            try {
                                targetEl.dispatchEvent(new PointerEvent('pointerover', pH));
                                targetEl.dispatchEvent(new PointerEvent('pointerenter', eH));
                                targetEl.dispatchEvent(new PointerEvent('pointermove', pH));
                            } catch(err) {}
                            targetEl.dispatchEvent(new MouseEvent('mouseover', pH));
                            targetEl.dispatchEvent(new MouseEvent('mouseenter', eH));
                            targetEl.dispatchEvent(new MouseEvent('mousemove', pH));
                            reportToTop(window.__dino_frame_id);
                        } else if (act === 'clear') {
                            try { targetEl.focus(); } catch(err) {}
                            targetEl.value = '';
                            targetEl.dispatchEvent(new Event('input', { bubbles: true }));
                            targetEl.dispatchEvent(new Event('change', { bubbles: true }));
                            reportToTop(window.__dino_frame_id);
                        }
                        replyActionResult({ success: true, message: 'Executed ' + act + ' on ' + targetId + ' in frame', elementId: targetId });
                    }
                });

                if (document.readyState === 'loading') {
                    document.addEventListener('DOMContentLoaded', function() { reportToTop(); });
                } else {
                    reportToTop();
                }
                window.addEventListener('load', function() { reportToTop(); });
                window.addEventListener('pageshow', function() { reportToTop(); });
            }
        })();
        """
        ucc.addUserScript(WKUserScript(source: framePiercerScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        ucc.addUserScript(WKUserScript(source: DinoDOMScript.core, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient))

        return config
    }
}
