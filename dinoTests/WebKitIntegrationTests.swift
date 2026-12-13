import XCTest
import Network
import WebKit
@testable import Dino

private final class FixtureHTTPServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "dino.tests.fixture.http")
    private(set) var port: UInt16 = 0

    init() throws {
        let params = NWParameters.tcp
        listener = try NWListener(using: params, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.port = self?.listener.port?.rawValue ?? 0
                ready.signal()
            }
        }
        listener.newConnectionHandler = { conn in
            conn.start(queue: self.queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let firstLine = req.components(separatedBy: "\r\n").first ?? ""
                let path = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"

                let html: String
                if path.hasPrefix("/next") {
                    html = "<!doctype html><html><head><title>Next Page</title></head><body><h1>Arrived</h1></body></html>"
                } else {
                    html = """
                    <!doctype html>
                    <html>
                    <head><title>Fixture</title></head>
                    <body>
                      <input id="name" type="text" placeholder="Name" />
                      <select id="choice">
                        <option value="alpha">Alpha</option>
                        <option value="beta">Beta</option>
                      </select>
                      <button id="go" onclick="document.getElementById('out').textContent = document.getElementById('name').value + ':' + document.getElementById('choice').value;">Apply</button>
                      <div id="out">idle</div>
                    </body>
                    </html>
                    """
                }
                let body = Data(html.utf8)
                let headers = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                var payload = Data(headers.utf8)
                payload.append(body)
                conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
    }

    func stop() {
        listener.cancel()
    }
}

@MainActor
final class WebKitIntegrationTests: XCTestCase {
    private var server: FixtureHTTPServer?

    override func setUp() async throws {
        server = try FixtureHTTPServer()
    }

    override func tearDown() async throws {
        server?.stop()
        server = nil
    }

    func testTabSnapshotTypeClickSelectAndIsolatedEvaluation() async throws {
        guard let port = server?.port, port > 0 else {
            XCTFail("Fixture HTTP server failed to bind")
            return
        }

        let tab = Tab(initialURL: nil, isIncognito: true, isGhost: true)
        tab.webView.frame = NSRect(x: 0, y: 0, width: 1024, height: 768)
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        tab.load(url: url)

        let deadline = Date().addingTimeInterval(10)
        while tab.isLoading && Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 250_000_000)

        let snapshot = try await tab.getSemanticTree()
        XCTAssertTrue(snapshot.title == "Fixture" || snapshot.elements.contains(where: { $0.tag == "button" }))

        let typeRes = try await tab.performAction(DinoAction(action: "type", target: "#name", text: "Dino 🚀", clear: true))
        XCTAssertTrue(typeRes.success, typeRes.message)

        let selectRes = try await tab.performAction(DinoAction(action: "selectOption", target: "#choice", optionValue: "beta"))
        XCTAssertTrue(selectRes.success, selectRes.message)

        let clickRes = try await tab.performAction(DinoAction(action: "click", target: "#go"))
        XCTAssertTrue(clickRes.success, clickRes.message)

        let output = try await tab.webView.callAsyncJavaScript(
            "return document.getElementById('out').textContent;",
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        XCTAssertEqual(output as? String, "Dino 🚀:beta")

        // Verify world isolation: isolated variable does not leak to page world
        _ = try await tab.webView.callAsyncJavaScript(
            "window.__dino_iso_probe = 42;",
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        let pageLeak = try await tab.webView.callAsyncJavaScript(
            "return window.__dino_iso_probe ?? null;",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        XCTAssertTrue(pageLeak == nil || pageLeak is NSNull)
    }

    func testTabActionQueueSerializesConcurrentTasks() async throws {
        let tab = Tab(initialURL: nil, isIncognito: true, isGhost: true)
        final class LogBox: @unchecked Sendable {
            var entries: [Int] = []
        }
        let box = LogBox()

        let first = Task { @MainActor in
            await tab.actionQueue.acquire()
            try? await Task.sleep(nanoseconds: 60_000_000)
            box.entries.append(1)
            await tab.actionQueue.release()
        }
        let second = Task { @MainActor in
            await tab.actionQueue.acquire()
            box.entries.append(2)
            await tab.actionQueue.release()
        }
        _ = await (first.value, second.value)
        XCTAssertEqual(box.entries, [1, 2])
    }

    func testDriverThrowsCleanlyAfterTabDeallocation() async {
        weak var weakTab: Tab?
        let driver: TabAutomationDriver = {
            let tab = Tab(initialURL: nil, isIncognito: true, isGhost: true)
            weakTab = tab
            return tab.driver
        }()
        XCTAssertNil(weakTab)
        do {
            _ = try await driver.evalIsolated("1 + 1")
            XCTFail("Expected driver call after Tab deallocation to throw cleanly")
        } catch {
            // Clean error throw without unowned crash
        }
    }

    func testTabCleanupCancelsActionQueueWaiters() async {
        let tab = Tab(initialURL: nil, isIncognito: true, isGhost: true)
        await tab.actionQueue.acquire()
        let waiter = Task { @MainActor in
            await tab.actionQueue.acquire()
            await tab.actionQueue.release()
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        tab.cleanup()
        await waiter.value
    }

    func testServerResolveTabUsesOneBasedIndexingWithoutZeroCollision() {
        let store = BrowserStore(headless: true)
        let t1 = store.newTab(url: nil, isIncognito: true, isGhost: false, select: false)
        let t2 = store.newTab(url: nil, isIncognito: true, isGhost: false, select: false)
        DinoAgentServer.shared.store = store
        defer {
            DinoAgentServer.shared.store = nil
            store.closeTab(id: t1.id)
            store.closeTab(id: t2.id)
        }

        XCTAssertNil(DinoAgentServer.shared.resolveTab(id: "0"))
        XCTAssertEqual(DinoAgentServer.shared.resolveTab(id: "1")?.id, store.tabs.first?.id)
        XCTAssertNotNil(DinoAgentServer.shared.extractTabId(queryItem: { _ in nil }, bodyJSON: ["tabId": t2.id.uuidString]))
    }

    func testOfflinePageRendersWithoutEmbeddedGiantBase64Literal() {
        let html = DinoOfflinePage.html(for: URL(string: "https://offline.example")!)
        XCTAssertTrue(html.contains("uh oh! your internets broken"))
        XCTAssertTrue(html.contains("https://offline.example"))
        XCTAssertTrue(html.contains("data:image/png;base64,"))
    }

    func testDownloadManagerCancelWakesWaiters() async {
        let dlItem = DownloadItem(
            originalURL: URL(string: "https://example.com/file.zip")!,
            suggestedFilename: "file.zip",
            manager: DownloadManager.shared
        )
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            DownloadManager.shared.cancel(item: dlItem)
        }
        let result = await DownloadManager.shared.waitForDownload(timeoutMs: 2000, filename: "file.zip")
        XCTAssertEqual(result["success"] as? Bool, false)
        XCTAssertEqual(dlItem.state, .cancelled)
    }

    func testExtensionSessionStorageAndMainWorldPreparation() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dino-ext-mv3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let src = tmp.appendingPathComponent("raw")
        let dst = tmp.appendingPathComponent("prepared")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)

        let manifest = """
        {
          "manifest_version": 3,
          "name": "Wallet Mock",
          "version": "1.0",
          "permissions": ["storage"],
          "host_permissions": ["<all_urls>"],
          "background": { "service_worker": "bg.js" },
          "content_scripts": [
            { "matches": ["<all_urls>"], "js": ["inpage.js"], "world": "MAIN", "run_at": "document_start" },
            { "matches": ["<all_urls>"], "js": ["content.js"], "run_at": "document_start" }
          ]
        }
        """
        try manifest.write(to: src.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "console.log('bg');".write(to: src.appendingPathComponent("bg.js"), atomically: true, encoding: .utf8)
        try "window.ethereum = { isMock: true };".write(to: src.appendingPathComponent("inpage.js"), atomically: true, encoding: .utf8)
        try "console.log('content');".write(to: src.appendingPathComponent("content.js"), atomically: true, encoding: .utf8)

        try ExtensionShims.prepareStagedCopy(from: src, into: dst, forceRefresh: true)
        let stagedManifestData = try Data(contentsOf: dst.appendingPathComponent("manifest.json"))
        let stagedManifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: stagedManifestData) as? [String: Any])
        let contentScripts = try XCTUnwrap(stagedManifest["content_scripts"] as? [[String: Any]])
        XCTAssertEqual(contentScripts[0]["js"] as? [String], ["inpage.js"])
        XCTAssertEqual(contentScripts[1]["js"] as? [String], [ExtensionShims.file, "content.js"])

        let ext = try await WKWebExtension(resourceBaseURL: dst)
        let ctx = WKWebExtensionContext(for: ext)
        ctx.uniqueIdentifier = "wallet-mock-\(UUID().uuidString)"
        defer { ExtensionShims.purgeState(for: ctx.uniqueIdentifier) }

        let setReply = try await ExtensionShims.answer(["api": "storage.session.set", "args": [["unlocked": true, "account": "0xabc"]]], from: ctx, manager: ExtensionManager.shared) as? [String: Any]
        let setChanges = try XCTUnwrap(setReply?["value"] as? [String: Any])
        let unlockedChange = try XCTUnwrap(setChanges["unlocked"] as? [String: Any])
        XCTAssertNil(unlockedChange["oldValue"])
        XCTAssertEqual(unlockedChange["newValue"] as? Bool, true)

        let updateReply = try await ExtensionShims.answer(["api": "storage.session.set", "args": [["unlocked": false]]], from: ctx, manager: ExtensionManager.shared) as? [String: Any]
        let updateUnlocked = try XCTUnwrap(((updateReply?["value"] as? [String: Any])?["unlocked"] as? [String: Any]))
        XCTAssertEqual(updateUnlocked["oldValue"] as? Bool, true)
        XCTAssertEqual(updateUnlocked["newValue"] as? Bool, false)

        let getReply = try await ExtensionShims.answer(["api": "storage.session.get", "args": [["unlocked", "missing"]]], from: ctx, manager: ExtensionManager.shared) as? [String: Any]
        let gotDict = try XCTUnwrap(getReply?["value"] as? [String: Any])
        XCTAssertEqual(gotDict["unlocked"] as? Bool, false)
        XCTAssertNil(gotDict["missing"])

        let rmReply = try await ExtensionShims.answer(["api": "storage.session.remove", "args": ["unlocked"]], from: ctx, manager: ExtensionManager.shared) as? [String: Any]
        XCTAssertNotNil((rmReply?["value"] as? [String: Any])?["unlocked"])

        let afterClear = try await ExtensionShims.answer(["api": "storage.session.get", "args": []], from: ctx, manager: ExtensionManager.shared) as? [String: Any]
        XCTAssertEqual((afterClear?["value"] as? [String: Any])?.count, 1)

        let compatSrc = tmp.appendingPathComponent("compat-check")
        try FileManager.default.createDirectory(at: compatSrc, withIntermediateDirectories: true)
        try """
        {"manifest_version":3,"name":"HW","version":"1.0","permissions":["storage","hid","debugger"],"optional_permissions":["usb"]}
        """.write(to: compatSrc.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        let warnings = ExtensionManager.compatibilityWarnings(in: compatSrc)
        XCTAssertEqual(warnings, ["hid", "debugger", "usb"])
    }

    func testTabExactConfigurationAndActionQueueMutualExclusion() async {
        let customConfig = WKWebViewConfiguration()
        let popupTab = Tab(initialURL: nil, configuration: customConfig, exactConfiguration: true)
        XCTAssertTrue(popupTab.webView.configuration.userContentController === customConfig.userContentController)
        popupTab.cleanup()

        let queue = TabActionQueue()
        let firstAcquired = await queue.acquire()
        XCTAssertTrue(firstAcquired)

        let waiterTask = Task { await queue.acquire() }
        try? await Task.sleep(nanoseconds: 25_000_000)
        await queue.cancelAll()
        let waiterAcquired = await waiterTask.value
        XCTAssertFalse(waiterAcquired)

        // Mutex must remain held until the first holder releases.
        var thirdAcquired = false
        let thirdTask = Task {
            let ok = await queue.acquire()
            thirdAcquired = ok
            if ok { await queue.release() }
        }
        try? await Task.sleep(nanoseconds: 25_000_000)
        XCTAssertFalse(thirdAcquired)

        await queue.release()
        await thirdTask.value
        XCTAssertTrue(thirdAcquired)
    }

    func testColdTierReclaimsWebViewAndRehydratesAndOfflineLoadHasNoFake200() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("dino-cold-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pageURL = tmpDir.appendingPathComponent("page.html")
        try "<!doctype html><html><title>Cold Test</title><body><button id='btn'>OK</button></body></html>"
            .write(to: pageURL, atomically: true, encoding: .utf8)

        let tab = Tab(initialURL: nil, isIncognito: true)
        defer { tab.cleanup() }
        tab.load(url: pageURL)

        let loadDeadline = Date().addingTimeInterval(5.0)
        while tab.isLoading && Date() < loadDeadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNotNil(tab.webViewIfLoaded)
        XCTAssertEqual(tab.url?.lastPathComponent, "page.html")

        tab.dehydrateToCold(force: true)
        XCTAssertEqual(tab.tier, .cold)
        XCTAssertNil(tab.webViewIfLoaded)
        XCTAssertEqual(tab.url?.lastPathComponent, "page.html")

        tab.hydrateToHot()
        XCTAssertEqual(tab.tier, .hot)
        XCTAssertNotNil(tab.webViewIfLoaded)

        // Verify offline/dead-port failure records error and never adds a spurious 200 document entry
        let deadTab = Tab(initialURL: nil, isIncognito: true)
        defer { deadTab.cleanup() }
        deadTab.load(url: URL(string: "http://127.0.0.1:59999/dead")!)
        let failDeadline = Date().addingTimeInterval(5.0)
        while deadTab.lastNavigationError == nil && Date() < failDeadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNotNil(deadTab.lastNavigationError)
        XCTAssertFalse(deadTab.networkEntries.contains(where: { $0.type == "document" && $0.status == 200 }))
    }

    func testMockedMainFrameNavigationSettlesQuicklyWithoutTimeout() async throws {
        let tab = Tab(initialURL: nil, isIncognito: true)
        defer { tab.cleanup() }

        tab.mockRoutes = [[
            "url": "https://mocked.dino.invalid/*",
            "status": 200,
            "contentType": "text/html",
            "body": "<html><head><title>Mocked Page</title></head><body><h1>Mock Route Rendered</h1></body></html>"
        ]]
        tab.syncMockRoutes()
        tab.load(url: URL(string: "https://mocked.dino.invalid/hello")!)

        let settled = await tab.driver.waitForNavigationSettled(timeout: 5.0)
        XCTAssertTrue(settled, "Mocked main-frame navigation must settle rapidly instead of hanging until 15s timeout")
        XCTAssertFalse(tab.isLoading)
        XCTAssertNil(tab.lastNavigationError)
        XCTAssertEqual(tab.lastDocumentHTTPStatus, 200)

        let bodyText = try? await tab.webViewIfLoaded?.evaluateJavaScript("document.body ? document.body.innerText : ''") as? String
        XCTAssertTrue(bodyText?.contains("Mock Route Rendered") == true)
    }

    func testContentRuleListBlocksScriptSubresources() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("dino-block-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let jsURL = tmpDir.appendingPathComponent("blocked-script.js")
        try "window.__scriptLoaded = true;".write(to: jsURL, atomically: true, encoding: .utf8)

        let htmlURL = tmpDir.appendingPathComponent("index.html")
        try "<html><body><script src=\"blocked-script.js\"></script></body></html>".write(to: htmlURL, atomically: true, encoding: .utf8)

        let tab = Tab(initialURL: nil, isIncognito: true)
        defer { tab.cleanup() }
        tab.blockedURLPatterns = ["*blocked-script.js*"]
        await tab.syncBlockedContentRules()

        tab.allowNextFileNavigation = true
        tab.load(url: htmlURL)
        _ = await tab.driver.waitForNavigationSettled(timeout: 4.0)
        try await Task.sleep(nanoseconds: 100_000_000)

        let loaded = try? await tab.webViewIfLoaded?.evaluateJavaScript("Boolean(window.__scriptLoaded)") as? Bool
        XCTAssertNotEqual(loaded, true, "Blocked script pattern must prevent <script> subresource execution via WKContentRuleList")
    }

    func testHeadlessMemoryGovernorEnforcesTwoWarmCapAndDehydratesOlderTabs() async throws {
        let store = BrowserStore(headless: true)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("dino-mem-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        var createdTabs: [Tab] = []
        for idx in 0..<5 {
            let fileURL = tmpDir.appendingPathComponent("p\(idx).html")
            try "<html><title>P\(idx)</title><body><p>Page \(idx)</p></body></html>".write(to: fileURL, atomically: true, encoding: .utf8)
            let t = store.newTab(url: fileURL, isIncognito: true, isGhost: false, select: true)
            createdTabs.append(t)
        }
        defer {
            for t in createdTabs { store.closeTab(id: t.id) }
        }

        // Allow navigation/governor callbacks to settle cleanly
        try await Task.sleep(nanoseconds: 350_000_000)
        for t in createdTabs {
            _ = await t.driver.waitForNavigationSettled(timeout: 2.0)
        }
        store.enforceMemoryGovernor()

        let loadedCount = store.tabs.filter { $0.webViewIfLoaded != nil }.count
        XCTAssertLessThanOrEqual(loadedCount, BrowserStore.maxHeadlessWarmTabs, "Headless store should retain at most maxHeadlessWarmTabs (\(BrowserStore.maxHeadlessWarmTabs)) live WKWebViews")
        XCTAssertEqual(BrowserStore.maxHeadlessWarmTabs, 2)
    }
}
