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
}
