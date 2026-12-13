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
    let title = (tab.webViewIfLoaded?.title?.isEmpty == false ? tab.webViewIfLoaded?.title : tab.title) ?? ""
    let urlStr = (tab.webViewIfLoaded?.url?.absoluteString ?? tab.url?.absoluteString) ?? "about:blank"
    var info: [String: Any] = [
        "targetId": tabId,
        "type": "page",
        "title": title,
        "url": urlStr,
        "attached": false,
        "canAccessOpener": tab.openerTabId != nil,
        "browserContextId": "default"
    ]
    if let opener = tab.openerTabId?.uuidString {
        info["openerId"] = opener
    }
    return info
}

@MainActor
func cdpTargetJSON(for tab: Tab, serverPort: UInt16, token: String? = nil) -> [String: Any] {
    let tabId = tab.id.uuidString
    let title = (tab.webViewIfLoaded?.title?.isEmpty == false ? tab.webViewIfLoaded?.title : tab.title) ?? ""
    let urlStr = (tab.webViewIfLoaded?.url?.absoluteString ?? tab.url?.absoluteString) ?? "about:blank"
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
        let urlStr = tab.webViewIfLoaded?.url?.absoluteString ?? tab.url?.absoluteString ?? ""
        let origin = tab.webViewIfLoaded?.url?.host ?? tab.url?.host ?? ""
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
        let rsv = b0 & 0x70
        let opcode = b0 & 0x0F
        let isMasked = (b1 & 0x80) != 0
        var payloadLen = UInt64(b1 & 0x7F)

        // RFC 6455 §5.1 / §5.2: RSV1-3 must be 0 when no extensions are negotiated; client frames must be masked; control frames cannot fragment or exceed 125 bytes.
        guard rsv == 0, isMasked else {
            return .protocolError(1002)
        }
        if (opcode & 0x08) != 0 && (!fin || payloadLen > 125) {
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
                sendCloseFrame(code: closeCode, closeAfter: true)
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
                sendCloseFrame(code: 1002, closeAfter: true)
                return
            }
            if UInt64(fragmentedPayload.count + payload.count) > CDPWebSocketFrameParser.maxPayloadBytes {
                sendCloseFrame(code: 1009, closeAfter: true)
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
                sendCloseFrame(code: 1002, closeAfter: true)
                return
            }
            if fin {
                dispatchCompletedPayload(opcode: opcode, payload: payload)
            } else {
                fragmentedOpcode = opcode
                fragmentedPayload = payload
            }
        case 0x8: // Close frame
            sendCloseFrame(code: 1000, closeAfter: true)
        case 0x9: // Ping frame
            sendPongFrame(payload: payload)
        case 0xA: // Pong frame
            break
        default:
            sendCloseFrame(code: 1002, closeAfter: true)
        }
    }

    private func dispatchCompletedPayload(opcode: UInt8, payload: Data) {
        if opcode == 0x1 || opcode == 0x2 {
            if let text = String(data: payload, encoding: .utf8) {
                handleMessage(text)
            } else if opcode == 0x1 {
                sendCloseFrame(code: 1007, closeAfter: true)
            }
        }
    }

    private func sendCloseFrame(code: UInt16 = 1000, closeAfter: Bool = false) {
        var frame = Data([0x88, 0x02])
        var beCode = code.bigEndian
        withUnsafeBytes(of: &beCode) { frame.append(contentsOf: $0) }
        connection.send(content: frame, completion: .contentProcessed { [weak self] _ in
            if closeAfter {
                Task { @MainActor [weak self] in
                    self?.close()
                }
            }
        })
    }

    private func sendPongFrame(payload: Data) {
        let bounded = payload.prefix(125)
        var frame = Data([0x8A, UInt8(bounded.count)])
        frame.append(bounded)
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

    func resolveTargetTab(sessionId: String?) -> Tab? {
        if let sessId = sessionId, let tabId = sessionMap[sessId] {
            return server?.store?.tabs.first(where: { $0.id == tabId })
        }
        if let pageId = self.pageTabId {
            return server?.store?.tabs.first(where: { $0.id == pageId })
        }
        return server?.store?.activeTab
    }

    private var lastCommandTask: Task<Void, Never>? = nil

    func handleMessage(_ text: String) {
        DinoHeadlessManager.shared.recordActivity()
        guard let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            sendText(#"{"id":null,"error":{"code":-32700,"message":"Parse error"}}"#)
            return
        }

        let id = json["id"]
        let method = json["method"] as? String ?? ""
        let params = (json["params"] as? [String: Any]) ?? [:]
        let sessionId = json["sessionId"] as? String

        let prevTask = lastCommandTask
        lastCommandTask = Task { @MainActor in
            _ = await prevTask?.value
            await self.dispatchCDP(id: id, method: method, params: params, sessionId: sessionId)
        }
    }
}
