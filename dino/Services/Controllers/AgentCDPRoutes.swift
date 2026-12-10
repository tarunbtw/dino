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

// MARK: - Helpers for CDP Target Formatting

@MainActor
func cdpTargetInfo(for tab: Tab?, serverPort: UInt16) -> [String: Any] {
    guard let tab = tab else {
        return [
            "targetId": UUID().uuidString,
            "type": "page",
            "title": "Dino",
            "url": "about:blank",
            "attached": false,
            "canAccessOpener": false,
            "browserContextId": "default"
        ]
    }
    let tabId = tab.id.uuidString
    let title = (tab.webView.title?.isEmpty == false ? tab.webView.title : tab.title) ?? ""
    let urlStr = (tab.webView.url?.absoluteString ?? tab.url?.absoluteString) ?? "about:blank"
    return [
        "targetId": tabId,
        "type": "page",
        "title": title,
        "url": urlStr,
        "attached": false,
        "canAccessOpener": false,
        "browserContextId": "default"
    ]
}

@MainActor
func cdpTargetJSON(for tab: Tab, serverPort: UInt16, token: String? = nil) -> [String: Any] {
    let tabId = tab.id.uuidString
    let title = (tab.webView.title?.isEmpty == false ? tab.webView.title : tab.title) ?? ""
    let urlStr = (tab.webView.url?.absoluteString ?? tab.url?.absoluteString) ?? "about:blank"
    var wsUrl = "ws://127.0.0.1:\(serverPort)/devtools/page/\(tabId)"
    if let tok = token, !tok.isEmpty {
        wsUrl += "?token=\(tok)"
    }
    let devtoolsFrontendUrl = "/devtools/inspector.html?ws=127.0.0.1:\(serverPort)/devtools/page/\(tabId)"
    return [
        "description": "",
        "devtoolsFrontendUrl": devtoolsFrontendUrl,
        "id": tabId,
        "title": title,
        "type": "page",
        "url": urlStr,
        "webSocketDebuggerUrl": wsUrl
    ]
}

func cdpRemoteObject(from value: Any?) -> [String: Any] {
    guard let value = value else {
        return ["type": "undefined"]
    }
    if let b = value as? Bool {
        return ["type": "boolean", "value": b]
    }
    if let n = value as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() {
            return ["type": "boolean", "value": n.boolValue]
        }
        return ["type": "number", "value": n]
    }
    if let s = value as? String {
        return ["type": "string", "value": s]
    }
    if let dict = value as? [String: Any] {
        return ["type": "object", "value": dict]
    }
    if let arr = value as? [Any] {
        return ["type": "object", "value": arr]
    }
    return ["type": "object", "description": "\(value)"]
}

// MARK: - CDP Session Manager

@MainActor
final class DinoCDPSessionManager {
    static let shared = DinoCDPSessionManager()

    private var sessions: [ObjectIdentifier: DinoCDPWebSocketSession] = [:]

    private init() {}

    func startSession(connection: NWConnection, path: String, server: DinoAgentServer) {
        let session = DinoCDPWebSocketSession(connection: connection, path: path, server: server)
        sessions[ObjectIdentifier(session)] = session
        session.start()
    }

    func unregister(session: DinoCDPWebSocketSession) {
        sessions.removeValue(forKey: ObjectIdentifier(session))
    }

    func closeAllSessions() {
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        for session in activeSessions {
            session.close()
        }
    }

    func notifyTargetCreated(tab: Tab, serverPort: UInt16) {
        let info = cdpTargetInfo(for: tab, serverPort: serverPort)
        for session in sessions.values {
            if session.discoveryEnabled {
                session.sendEvent(method: "Target.targetCreated", params: ["targetInfo": info])
            }
            if session.autoAttachEnabled {
                let sessId = UUID().uuidString
                session.sessionMap[sessId] = tab.id
                session.sendEvent(method: "Target.attachedToTarget", params: [
                    "sessionId": sessId,
                    "targetInfo": info,
                    "waitingForDebugger": false
                ])
            }
        }
    }

    func notifyFrameNavigated(tab: Tab) {
        let frameId = tab.id.uuidString
        let urlStr = tab.webView.url?.absoluteString ?? tab.url?.absoluteString ?? ""
        let origin = tab.webView.url?.host ?? tab.url?.host ?? ""
        let frameObj: [String: Any] = [
            "frame": [
                "id": frameId,
                "loaderId": frameId,
                "url": urlStr,
                "securityOrigin": origin,
                "mimeType": "text/html"
            ]
        ]
        for session in sessions.values {
            if session.pageTabId == tab.id {
                session.sendEvent(method: "Page.frameNavigated", params: frameObj)
            }
            for (sessId, tid) in session.sessionMap where tid == tab.id {
                session.sendEvent(method: "Page.frameNavigated", params: frameObj, sessionId: sessId)
            }
        }
    }

    func notifyLoadEventFired(tab: Tab) {
        let params: [String: Any] = ["timestamp": Date().timeIntervalSince1970]
        for session in sessions.values {
            if session.pageTabId == tab.id {
                session.sendEvent(method: "Page.loadEventFired", params: params)
            }
            for (sessId, tid) in session.sessionMap where tid == tab.id {
                session.sendEvent(method: "Page.loadEventFired", params: params, sessionId: sessId)
            }
        }
    }

    func notifyTargetDestroyed(tabId: String) {
        for session in sessions.values where session.discoveryEnabled {
            session.sendEvent(method: "Target.targetDestroyed", params: ["targetId": tabId])
        }
    }
}

// MARK: - RFC 6455 Frame Decoder

nonisolated enum CDPWebSocketFrameParser {
    static let maxPayloadBytes: UInt64 = 16 * 1024 * 1024

    enum DecodeResult {
        case incomplete
        case protocolError(UInt16)
        case frame(opcode: UInt8, fin: Bool, payload: Data, consumed: Int)
    }

    static func decodeNextFrame(from buffer: Data) -> DecodeResult {
        guard buffer.count >= 2 else { return .incomplete }
        let b0 = buffer[buffer.startIndex]
        let b1 = buffer[buffer.startIndex + 1]

        let fin = (b0 & 0x80) != 0
        let opcode = b0 & 0x0F
        let isMasked = (b1 & 0x80) != 0
        var payloadLen = UInt64(b1 & 0x7F)

        // RFC 6455 §5.1 requires every client-to-server frame to be masked.
        guard isMasked else {
            return .protocolError(1002)
        }

        var headerSize = 2
        if payloadLen == 126 {
            headerSize = 4
            guard buffer.count >= headerSize else { return .incomplete }
            let high = UInt64(buffer[buffer.startIndex + 2])
            let low = UInt64(buffer[buffer.startIndex + 3])
            payloadLen = (high << 8) | low
        } else if payloadLen == 127 {
            headerSize = 10
            guard buffer.count >= headerSize else { return .incomplete }
            var len: UInt64 = 0
            for i in 0..<8 {
                len = (len << 8) | UInt64(buffer[buffer.startIndex + 2 + i])
            }
            payloadLen = len
        }

        // Reject oversized payloads BEFORE converting UInt64 -> Int to prevent arithmetic overflow traps.
        guard payloadLen <= maxPayloadBytes else {
            return .protocolError(1009)
        }

        let maskOffset = buffer.startIndex + headerSize
        headerSize += 4
        guard buffer.count >= headerSize else { return .incomplete }
        let maskKey: [UInt8] = [
            buffer[maskOffset],
            buffer[maskOffset + 1],
            buffer[maskOffset + 2],
            buffer[maskOffset + 3]
        ]

        let payloadIntLen = Int(payloadLen)
        let totalFrameSize = headerSize + payloadIntLen
        guard buffer.count >= totalFrameSize else { return .incomplete }

        let payloadStart = buffer.startIndex + headerSize
        let payloadEnd = payloadStart + payloadIntLen
        var payloadData = buffer.subdata(in: payloadStart..<payloadEnd)
        for i in 0..<payloadData.count {
            payloadData[payloadData.startIndex + i] ^= maskKey[i % 4]
        }
        return .frame(opcode: opcode, fin: fin, payload: payloadData, consumed: totalFrameSize)
    }
}

// MARK: - RFC 6455 WebSocket CDP Protocol Session

@MainActor
final class DinoCDPWebSocketSession {
    let connection: NWConnection
    let pageTabId: UUID?
    weak var server: DinoAgentServer?

    var discoveryEnabled: Bool = false
    var autoAttachEnabled: Bool = false
    var sessionMap: [String: UUID] = [:]
    private var buffer = Data()
    private var fragmentedOpcode: UInt8? = nil
    private var fragmentedPayload = Data()
    private var isClosed = false

    init(connection: NWConnection, path: String, server: DinoAgentServer) {
        self.connection = connection
        self.server = server

        if path.contains("/devtools/page/") {
            let idPart = path.components(separatedBy: "/devtools/page/").last?.components(separatedBy: "/").first ?? ""
            self.pageTabId = UUID(uuidString: idPart)
        } else {
            self.pageTabId = nil
        }
    }

    func start() {
        receiveLoop()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        DinoCDPSessionManager.shared.unregister(session: self)
        connection.cancel()
    }

    private func receiveLoop() {
        guard !isClosed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1048576) { [weak self] data, _, isComplete, error in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isClosed else { return }
                if error != nil {
                    self.close()
                    return
                }
                if let data = data, !data.isEmpty {
                    self.buffer.append(data)
                    self.processBuffer()
                }
                if isComplete {
                    self.close()
                } else {
                    self.receiveLoop()
                }
            }
        }
    }

    private func processBuffer() {
        while !isClosed {
            switch CDPWebSocketFrameParser.decodeNextFrame(from: buffer) {
            case .incomplete:
                return
            case .protocolError(let closeCode):
                sendCloseFrame(code: closeCode)
                close()
                return
            case .frame(let opcode, let fin, let payload, let consumed):
                buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + consumed))
                handleFrame(opcode: opcode, fin: fin, payload: payload)
            }
        }
    }

    private func handleFrame(opcode: UInt8, fin: Bool, payload: Data) {
        switch opcode {
        case 0x0: // Continuation frame
            guard let activeOp = fragmentedOpcode else {
                sendCloseFrame(code: 1002)
                close()
                return
            }
            if UInt64(fragmentedPayload.count + payload.count) > CDPWebSocketFrameParser.maxPayloadBytes {
                sendCloseFrame(code: 1009)
                close()
                return
            }
            fragmentedPayload.append(payload)
            if fin {
                let fullPayload = fragmentedPayload
                fragmentedOpcode = nil
                fragmentedPayload.removeAll(keepingCapacity: false)
                dispatchCompletedPayload(opcode: activeOp, payload: fullPayload)
            }
        case 0x1, 0x2: // Text or binary data frame
            guard fragmentedOpcode == nil else {
                sendCloseFrame(code: 1002)
                close()
                return
            }
            if fin {
                dispatchCompletedPayload(opcode: opcode, payload: payload)
            } else {
                fragmentedOpcode = opcode
                fragmentedPayload = payload
            }
        case 0x8: // Close frame
            sendCloseFrame(code: 1000)
            close()
        case 0x9: // Ping frame
            sendPongFrame(payload: payload)
        case 0xA: // Pong frame
            break
        default:
            sendCloseFrame(code: 1002)
            close()
        }
    }

    private func dispatchCompletedPayload(opcode: UInt8, payload: Data) {
        if opcode == 0x1 || opcode == 0x2 {
            if let text = String(data: payload, encoding: .utf8) {
                handleMessage(text)
            }
        }
    }

    private func sendCloseFrame(code: UInt16 = 1000) {
        var frame = Data([0x88, 0x02])
        var beCode = code.bigEndian
        withUnsafeBytes(of: &beCode) { frame.append(contentsOf: $0) }
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func sendPongFrame(payload: Data) {
        var frame = Data()
        frame.append(0x8A)
        let len = payload.count
        if len < 126 {
            frame.append(UInt8(len))
        } else if len <= 0xFFFF {
            frame.append(126)
            var be16 = UInt16(len).bigEndian
            withUnsafeBytes(of: &be16) { frame.append(contentsOf: $0) }
        } else {
            frame.append(127)
            var be64 = UInt64(len).bigEndian
            withUnsafeBytes(of: &be64) { frame.append(contentsOf: $0) }
        }
        frame.append(payload)
        connection.send(content: frame, completion: .contentProcessed { _ in })
    }

    func sendText(_ text: String) {
        guard !isClosed else { return }
        let payload = Data(text.utf8)
        var frame = Data()
        frame.append(0x81) // FIN + text opcode

        let len = payload.count
        if len < 126 {
            frame.append(UInt8(len))
        } else if len <= 0xFFFF {
            frame.append(126)
            var be16 = UInt16(len).bigEndian
            withUnsafeBytes(of: &be16) { frame.append(contentsOf: $0) }
        } else {
            frame.append(127)
            var be64 = UInt64(len).bigEndian
            withUnsafeBytes(of: &be64) { frame.append(contentsOf: $0) }
        }

        frame.append(payload)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if error != nil {
                Task { @MainActor [weak self] in
                    self?.close()
                }
            }
        })
    }

    func sendResult(id: Any?, result: Any, sessionId: String? = nil) {
        guard let id = id else { return }
        var response: [String: Any] = [
            "id": id,
            "result": result
        ]
        if let sess = sessionId {
            response["sessionId"] = sess
        }
        if let data = try? JSONSerialization.data(withJSONObject: response),
           let str = String(data: data, encoding: .utf8) {
            sendText(str)
        }
    }

    func sendError(id: Any?, code: Int, message: String, sessionId: String? = nil) {
        guard let id = id else { return }
        var response: [String: Any] = [
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        if let sess = sessionId {
            response["sessionId"] = sess
        }
        if let data = try? JSONSerialization.data(withJSONObject: response),
           let str = String(data: data, encoding: .utf8) {
            sendText(str)
        }
    }

    func sendEvent(method: String, params: [String: Any], sessionId: String? = nil) {
        var event: [String: Any] = [
            "method": method,
            "params": params
        ]
        if let sess = sessionId {
            event["sessionId"] = sess
        }
        if let data = try? JSONSerialization.data(withJSONObject: event),
           let str = String(data: data, encoding: .utf8) {
            sendText(str)
        }
    }

    private func resolveTargetTab(sessionId: String?) -> Tab? {
        if let sessId = sessionId, let tabId = sessionMap[sessId] {
            return server?.store?.tabs.first(where: { $0.id == tabId })
        }
        if let pageId = self.pageTabId {
            return server?.store?.tabs.first(where: { $0.id == pageId })
        }
        return server?.store?.activeTab
    }

    private func handleMessage(_ text: String) {
        DinoHeadlessManager.shared.recordActivity()
        guard let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
        }

        let id = json["id"]
        let method = json["method"] as? String ?? ""
        let params = (json["params"] as? [String: Any]) ?? [:]
        let sessionId = json["sessionId"] as? String

        Task { @MainActor in
            await self.dispatchCDP(id: id, method: method, params: params, sessionId: sessionId)
        }
    }

    private func dispatchCDP(id: Any?, method: String, params: [String: Any], sessionId: String?) async {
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

        case "Target.attachToTarget":
            let targetIdStr = params["targetId"] as? String ?? ""
            let tab = store?.tabs.first(where: { $0.id.uuidString == targetIdStr }) ?? store?.activeTab
            let sessId = UUID().uuidString
            if let tab = tab {
                sessionMap[sessId] = tab.id
            }
            sendResult(id: id, result: ["sessionId": sessId], sessionId: sessionId)
            if let tab = tab {
                let info = cdpTargetInfo(for: tab, serverPort: serverPort)
                sendEvent(method: "Target.attachedToTarget", params: [
                    "sessionId": sessId,
                    "targetInfo": info,
                    "waitingForDebugger": false
                ])
            }

        case "Target.detachFromTarget":
            if let sessId = params["sessionId"] as? String {
                sessionMap.removeValue(forKey: sessId)
                sendEvent(method: "Target.detachedFromTarget", params: ["sessionId": sessId])
            }
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Target.createTarget":
            let urlStr = params["url"] as? String
            let url = urlStr.flatMap { URL(string: $0) }
            if let store = store {
                let tab = store.newTab(url: url)
                DinoCDPSessionManager.shared.notifyTargetCreated(tab: tab, serverPort: serverPort)
                sendResult(id: id, result: ["targetId": tab.id.uuidString], sessionId: sessionId)
            } else {
                sendResult(id: id, result: ["targetId": UUID().uuidString], sessionId: sessionId)
            }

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
                for tab in store.tabs {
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

        // MARK: - Page Domain
        case "Page.navigate":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let urlStr = params["url"] as? String ?? ""
            guard let url = URL(string: urlStr) ?? URL(string: "https://" + urlStr),
                  let scheme = url.scheme?.lowercased() else {
                sendError(id: id, code: -32000, message: "Invalid URL", sessionId: sessionId)
                return
            }
            if scheme == "javascript" {
                sendError(id: id, code: -32000, message: "javascript: URLs are not permitted", sessionId: sessionId)
                return
            }
            if scheme == "file" {
                let filePath = url.path
                if DinoAgentServer.isSensitivePath(filePath) {
                    sendError(id: id, code: -32000, message: "Access to sensitive file or directory is blocked by Dino security policy", sessionId: sessionId)
                    return
                }
            }
            if let host = url.host, !host.isEmpty, !DinoAgentServer.shared.isDomainAllowed(host) {
                sendError(id: id, code: -32000, message: "Navigation to domain '\(host)' blocked by policy", sessionId: sessionId)
                return
            }
            tab.load(url: url)
            await tab.waitForNavigationSettled(timeout: 15.0)
            let frameId = tab.id.uuidString
            let loaderId = UUID().uuidString
            sendResult(id: id, result: ["frameId": frameId, "loaderId": loaderId], sessionId: sessionId)

        case "Page.reload":
            let tab = resolveTargetTab(sessionId: sessionId)
            tab?.webView.reload()
            sendResult(id: id, result: [:], sessionId: sessionId)

        case "Page.getFrameTree":
            let tab = resolveTargetTab(sessionId: sessionId)
            let frameId = tab?.id.uuidString ?? UUID().uuidString
            let frameObj: [String: Any] = [
                "id": frameId,
                "loaderId": frameId,
                "url": tab?.url?.absoluteString ?? "",
                "securityOrigin": tab?.url?.host ?? "",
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

        // MARK: - Runtime Domain
        case "Runtime.evaluate":
            guard let tab = resolveTargetTab(sessionId: sessionId) else {
                sendError(id: id, code: -32000, message: "Target tab not found", sessionId: sessionId)
                return
            }
            let expr = params["expression"] as? String ?? ""
            do {
                let res = try await tab.webView.evaluateJavaScript(expr)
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
            if let t = text, !t.isEmpty, keyEventType == "char" || (key == nil || key?.count == 1) {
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

        // MARK: - Session & Lifecycle Handshake Acks
        case "Page.enable", "Page.disable", "Runtime.enable", "Runtime.disable",
             "Runtime.runIfWaitingForDebugger", "Network.enable", "Network.disable",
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
            if let qURL = queryItem("url"), let parsed = URL(string: qURL) {
                targetURL = parsed
            } else if !queryString.isEmpty, let parsed = URL(string: queryString) {
                targetURL = parsed
            } else if let bodyData = bodyData,
                      let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
                      let urlStr = json["url"] as? String,
                      let parsed = URL(string: urlStr) {
                targetURL = parsed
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
