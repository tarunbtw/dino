//
//  DinoMCPServer.swift
//  dino
//
//  Created by tarun on 16/10/26.
//

import Foundation

/// Native, zero-dependency Model Context Protocol (MCP) server for Dino.
/// Bridges AI agent runtimes (Claude Code, Cursor, Antigravity) to Dino's running
/// engine via JSON-RPC 2.0 stdio, eliminating the need for Node.js or npm.
nonisolated final class DinoMCPServer {

    private static var port: Int {
        if let envStr = ProcessInfo.processInfo.environment["DINO_AGENT_PORT"],
           let p = Int(envStr) {
            return p
        }
        return Int(DinoAgentServer.defaultPort)
    }

    private static func loadToken() -> String? {
        if let envToken = ProcessInfo.processInfo.environment["DINO_TOKEN"], !envToken.isEmpty {
            return envToken.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let tokenFile = home.appendingPathComponent(".dino/agent-token")
        if let token = try? String(contentsOf: tokenFile, encoding: .utf8) {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private static func encodeQuery(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private final class RequestState: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false
        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _cancelled
        }
        func cancel() {
            lock.lock()
            _cancelled = true
            lock.unlock()
        }
    }

    private static let workQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "dino.mcp.worker"
        q.maxConcurrentOperationCount = 8
        return q
    }()
    private static let inflightLock = NSLock()
    private static var inflightRequests: [String: RequestState] = [:]

    private static func requestKey(for id: Any?) -> String? {
        guard let id = id else { return nil }
        if let s = id as? String { return "s:\(s)" }
        if let n = id as? NSNumber { return "n:\(n.stringValue)" }
        return "\(id)"
    }

    // MARK: - Auto-Registration & Configuration Export

    /// Prints a JSON configuration snippet for manual MCP server registration.
    static func printConfig() {
        let snippet = """
        {
          "mcpServers": {
            "dino": {
              "command": "dino",
              "args": ["mcp"]
            }
          }
        }
        """
        print(snippet)
    }

    /// Automatically registers Dino MCP server in Claude Desktop, Cursor, and/or Windsurf configuration files.
    static func install(target: String? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let claudeConfigURL = home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        let cursorConfigURL = home.appendingPathComponent(".cursor/mcp.json")
        let windsurfConfigURL = home.appendingPathComponent(".codeium/windsurf/mcp_config.json")

        var targetsToInstall: [(name: String, url: URL)] = []

        if let target = target?.lowercased() {
            switch target {
            case "claude", "claude-desktop":
                targetsToInstall.append(("Claude Desktop", claudeConfigURL))
            case "cursor":
                targetsToInstall.append(("Cursor", cursorConfigURL))
            case "windsurf":
                targetsToInstall.append(("Windsurf", windsurfConfigURL))
            default:
                print("dino: unknown MCP target '\(target)'. Supported targets: claude, cursor, windsurf")
                return
            }
        } else {
            let fm = FileManager.default
            if fm.fileExists(atPath: claudeConfigURL.deletingLastPathComponent().path) {
                targetsToInstall.append(("Claude Desktop", claudeConfigURL))
            }
            if fm.fileExists(atPath: cursorConfigURL.deletingLastPathComponent().path) {
                targetsToInstall.append(("Cursor", cursorConfigURL))
            }
            if fm.fileExists(atPath: windsurfConfigURL.deletingLastPathComponent().path) {
                targetsToInstall.append(("Windsurf", windsurfConfigURL))
            }
            if targetsToInstall.isEmpty {
                targetsToInstall.append(("Claude Desktop", claudeConfigURL))
                targetsToInstall.append(("Cursor", cursorConfigURL))
            }
        }

        let dinoServerEntry: [String: Any] = [
            "command": "dino",
            "args": ["mcp"]
        ]

        for (appName, url) in targetsToInstall {
            do {
                let fm = FileManager.default
                let parentDir = url.deletingLastPathComponent()
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

                var rootDict: [String: Any] = [:]
                if let existingData = try? Data(contentsOf: url),
                   let parsed = (try? JSONSerialization.jsonObject(with: existingData)) as? [String: Any] {
                    rootDict = parsed
                }

                var mcpServers = (rootDict["mcpServers"] as? [String: Any]) ?? [:]
                mcpServers["dino"] = dinoServerEntry
                rootDict["mcpServers"] = mcpServers

                let formattedData = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys])
                try formattedData.write(to: url, options: .atomic)
                print("✅ Successfully registered Dino MCP server in \(appName): \(url.path)")
            } catch {
                print("❌ Failed to register Dino MCP server in \(appName): \(error.localizedDescription)")
            }
        }
    }

    /// Synchronous stdio message loop executed when Dino is launched with `--mcp`.
    static func run() {
        let inputHandle = FileHandle.standardInput
        var buffer = Data()

        while true {
            let chunk = inputHandle.availableData
            if chunk.isEmpty {
                // EOF on stdin (parent agent closed connection)
                break
            }
            buffer.append(chunk)

            while let newlineIndex = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let lineData = buffer.subdata(in: 0..<newlineIndex)
                buffer.removeSubrange(0...newlineIndex)

                if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !line.isEmpty {
                    handleMessage(line)
                }
            }
        }
        if !buffer.isEmpty,
           let line = String(data: buffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !line.isEmpty {
            handleMessage(line)
        }
        workQueue.waitUntilAllOperationsAreFinished()
    }

    /// Processes a single JSON-RPC 2.0 request or notification line (internal for unit testing).
    static func handleMessage(_ rawLine: String) {
        guard let data = rawLine.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            sendError(id: nil, code: -32700, message: "Parse error: invalid JSON")
            return
        }

        let id = json["id"]
        guard let method = json["method"] as? String, !method.isEmpty else {
            if id != nil {
                sendError(id: id, code: -32600, message: "Invalid Request: missing 'method'")
            }
            return
        }
        let params = json["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String
            let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            let negotiatedVersion = (requestedVersion.flatMap { supportedVersions.contains($0) ? $0 : nil }) ?? "2025-11-25"
            let result: [String: Any] = [
                "protocolVersion": negotiatedVersion,
                "capabilities": [
                    "tools": [:] as [String: Any],
                    "resources": [:] as [String: Any],
                    "prompts": [:] as [String: Any]
                ],
                "serverInfo": [
                    "name": "dino-browser",
                    "version": DinoVersion.currentVersion
                ]
            ]
            sendResponse(id: id, result: result)

        case "notifications/initialized":
            break

        case "notifications/cancelled":
            if let reqKey = requestKey(for: params["requestId"]) {
                inflightLock.lock()
                let state = inflightRequests[reqKey]
                inflightLock.unlock()
                state?.cancel()
            }

        case "ping":
            sendResponse(id: id, result: [:] as [String: Any])

        case "tools/list":
            sendResponse(id: id, result: ["tools": toolsManifest])

        case "tools/call":
            guard let toolName = params["name"] as? String, !toolName.isEmpty else {
                sendError(id: id, code: -32602, message: "Invalid params: missing tool 'name'")
                return
            }
            let toolArgs = params["arguments"] as? [String: Any] ?? [:]
            let reqKey = requestKey(for: id)
            let state = RequestState()
            if let reqKey = reqKey {
                inflightLock.lock()
                inflightRequests[reqKey] = state
                inflightLock.unlock()
            }
            workQueue.addOperation {
                defer {
                    if let reqKey = reqKey {
                        inflightLock.lock()
                        inflightRequests.removeValue(forKey: reqKey)
                        inflightLock.unlock()
                    }
                }
                guard !state.isCancelled else { return }
                executeTool(name: toolName, args: toolArgs, id: id, requestState: state)
            }

        case "resources/list":
            sendResponse(id: id, result: ["resources": resourcesManifest])

        case "resources/read":
            guard let uri = params["uri"] as? String, !uri.isEmpty else {
                sendError(id: id, code: -32602, message: "Invalid params: missing resource 'uri'")
                return
            }
            workQueue.addOperation {
                handleResourceRead(uri: uri, id: id)
            }

        case "prompts/list":
            sendResponse(id: id, result: ["prompts": promptsManifest])

        case "prompts/get":
            guard let promptName = params["name"] as? String, !promptName.isEmpty else {
                sendError(id: id, code: -32602, message: "Invalid params: missing prompt 'name'")
                return
            }
            let promptArgs = (params["arguments"] as? [String: String]) ?? [:]
            handlePromptGet(name: promptName, args: promptArgs, id: id)

        default:
            if id != nil {
                sendError(id: id, code: -32601, message: "Method not found: \(method)")
            }
        }
    }

    private static func executeTool(name: String, args: [String: Any], id: Any?, requestState: RequestState? = nil) {
        func respondIfActive(_ res: Any?, _ err: String?) {
            if requestState?.isCancelled == true { return }
            respondTool(id: id, res: res, error: err)
        }

        switch name {
        case "dino_status":
            callDino(method: "GET", path: "/status") { res, err in
                respondIfActive(res, err)
            }

        case "dino_tabs":
            callDino(method: "GET", path: "/tabs") { res, err in
                respondIfActive(res, err)
            }

        case "dino_new_tab":
            callDino(method: "POST", path: "/tabs/new", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_switch_tab":
            callDino(method: "POST", path: "/tabs/switch", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_close_tab":
            callDino(method: "POST", path: "/tabs/close", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_navigate":
            let action = (args["action"] as? String)?.lowercased()
            if action == "back" {
                callDino(method: "POST", path: "/navigate/back", body: args) { res, err in respondIfActive(res, err) }
            } else if action == "forward" {
                callDino(method: "POST", path: "/navigate/forward", body: args) { res, err in respondIfActive(res, err) }
            } else if action == "reload" {
                callDino(method: "POST", path: "/navigate/reload", body: args) { res, err in respondIfActive(res, err) }
            } else {
                callDino(method: "POST", path: "/navigate", body: args) { res, err in respondIfActive(res, err) }
            }

        case "dino_snapshot":
            var qs: [String] = []
            if let l = args["limit"] as? Int { qs.append("limit=\(l)") }
            if let o = args["offset"] as? Int { qs.append("offset=\(o)") }
            if let v = args["viewportOnly"] as? Bool, v { qs.append("viewportOnly=true") }
            if let it = args["includeText"] as? Bool { qs.append("includeText=\(it)") }
            if let m = args["mode"] as? String { qs.append("mode=\(encodeQuery(m))") }
            if let r = args["role"] as? String { qs.append("role=\(encodeQuery(r))") }
            if let txt = args["text"] as? String { qs.append("text=\(encodeQuery(txt))") }
            if let tgt = args["target"] as? String { qs.append("target=\(encodeQuery(tgt))") }
            if let d = args["depth"] as? Int { qs.append("depth=\(d)") }
            if let trk = args["track"] as? Bool, trk { qs.append("track=true") }
            if let t = args["tabId"] as? String { qs.append("tabId=\(encodeQuery(t))") }
            if let u = args["unrestricted"] as? Bool, u { qs.append("unrestricted=true") }
            if let f = args["force"] as? Bool, f { qs.append("force=true") }
            let path = qs.isEmpty ? "/snapshot" : "/snapshot?" + qs.joined(separator: "&")
            callDino(method: "GET", path: path) { res, err in
                guard requestState?.isCancelled != true else { return }
                if let err = err {
                    respondTool(id: id, res: res, error: err)
                    return
                }
                guard let dict = res as? [String: Any] else {
                    respondTool(id: id, res: res, error: nil)
                    return
                }
                if (args["mode"] as? String) == "json" {
                    if let prettyData = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]),
                       let str = String(data: prettyData, encoding: .utf8) {
                        sendToolText(id: id, text: str)
                    } else {
                        respondTool(id: id, res: dict, error: nil)
                    }
                    return
                }
                let summary = dict["summary"] as? String ?? ""
                let tokens = dict["tokenEstimate"] as? Int ?? 0
                let urlStr = dict["url"] as? String ?? ""
                let title = dict["title"] as? String ?? ""
                let text = "=== Dino Semantic Perception ===\nTokens: ~\(tokens)\nURL: \(urlStr)\nTitle: \(title)\n\n\(summary)"
                sendToolText(id: id, text: text)
            }

        case "dino_diff":
            callDino(method: "POST", path: "/diff", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_extract":
            callDino(method: "POST", path: "/extract", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_action":
            callDino(method: "POST", path: "/action", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_upload":
            callDino(method: "POST", path: "/upload", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_wait":
            callDino(method: "POST", path: "/wait", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_find":
            callDino(method: "POST", path: "/find", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_extensions":
            let action = (args["action"] as? String)?.lowercased() ?? "list"
            if action == "toggle" || action == "enable" || action == "disable" {
                var body: [String: Any] = [:]
                if let extId = args["id"] as? String { body["id"] = extId }
                if action == "enable" { body["enabled"] = true }
                if action == "disable" { body["enabled"] = false }
                if let en = args["enabled"] as? Bool { body["enabled"] = en }
                callDino(method: "POST", path: "/extensions/toggle", body: body) { res, err in
                    respondIfActive(res, err)
                }
            } else {
                callDino(method: "GET", path: "/extensions") { res, err in
                    respondIfActive(res, err)
                }
            }

        case "dino_cookies":
            let action = (args["action"] as? String)?.lowercased() ?? "get"
            var qs: [String] = []
            if let ad = args["allDomains"] as? Bool, ad { qs.append("allDomains=true") }
            if let dom = args["domain"] as? String, !dom.isEmpty { qs.append("domain=\(encodeQuery(dom))") }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(encodeQuery(tid))") }
            let qsStr = qs.isEmpty ? "" : "?" + qs.joined(separator: "&")

            if action == "get" {
                callDino(method: "GET", path: "/cookies\(qsStr)") { res, err in respondIfActive(res, err) }
            } else if action == "clear" {
                callDino(method: "DELETE", path: "/cookies\(qsStr)") { res, err in respondIfActive(res, err) }
            } else {
                callDino(method: "POST", path: "/cookies", body: args) { res, err in respondIfActive(res, err) }
            }

        case "dino_screenshot":
            var qs: [String] = []
            if let l = args["labeled"] as? Bool, l { qs.append("labeled=true") }
            if let som = args["somCrop"] as? Bool, som { qs.append("somCrop=true") }
            if let fp = args["fullPage"] as? Bool, fp { qs.append("fullPage=true") }
            if let sc = args["scale"] as? NSNumber { qs.append("scale=\(sc)") }
            if let el = args["elementId"] as? String { qs.append("elementId=\(encodeQuery(el))") }
            if let clip = args["clip"] as? [String: Any],
               let x = clip["x"], let y = clip["y"], let w = clip["width"], let h = clip["height"] {
                qs.append("clip=\(x),\(y),\(w),\(h)")
            }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(encodeQuery(tid))") }
            let path = qs.isEmpty ? "/screenshot" : "/screenshot?" + qs.joined(separator: "&")
            callDinoRaw(method: "GET", path: path) { data, contentType, statusCode, err in
                guard requestState?.isCancelled != true else { return }
                if let err = err {
                    sendToolText(id: id, text: err, isError: true)
                    return
                }
                guard statusCode < 400, let data = data,
                      (contentType?.contains("image") == true || data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) else {
                    let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? "Screenshot capture failed"
                    sendToolText(id: id, text: text, isError: true)
                    return
                }
                let base64 = data.base64EncodedString()
                let result: [String: Any] = [
                    "content": [
                        [
                            "type": "image",
                            "data": base64,
                            "mimeType": "image/png"
                        ]
                    ],
                    "isError": false
                ]
                sendResponse(id: id, result: result)
            }

        case "dino_pdf":
            callDinoRaw(method: "POST", path: "/pdf", body: args) { data, contentType, statusCode, err in
                guard requestState?.isCancelled != true else { return }
                if let err = err {
                    sendToolText(id: id, text: err, isError: true)
                    return
                }
                guard statusCode < 400, let data = data, contentType?.contains("pdf") == true else {
                    let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? "PDF export failed"
                    sendToolText(id: id, text: text, isError: true)
                    return
                }
                let payload: [String: Any] = [
                    "success": true,
                    "mimeType": "application/pdf",
                    "byteCount": data.count,
                    "base64": data.base64EncodedString()
                ]
                if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                   let str = String(data: jsonData, encoding: .utf8) {
                    sendToolText(id: id, text: str)
                } else {
                    sendToolText(id: id, text: "Exported PDF (\(data.count) bytes)")
                }
            }

        case "dino_evaluate":
            callDino(method: "POST", path: "/evaluate", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_dialog":
            let hasMutation = args["policy"] != nil || args["action"] != nil || args["response"] != nil
            if hasMutation {
                callDino(method: "POST", path: "/dialog", body: args) { res, err in
                    respondIfActive(res, err)
                }
            } else {
                var qs = ""
                if let tid = args["tabId"] as? String, !tid.isEmpty {
                    qs = "?tabId=\(encodeQuery(tid))"
                }
                callDino(method: "GET", path: "/dialog\(qs)") { res, err in
                    respondIfActive(res, err)
                }
            }

        case "dino_console":
            var qs: [String] = []
            if let lvl = args["level"] as? String { qs.append("level=\(encodeQuery(lvl))") }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(encodeQuery(tid))") }
            let path = qs.isEmpty ? "/console" : "/console?" + qs.joined(separator: "&")
            let shouldClear = (args["clear"] as? Bool) == true
            callDino(method: "GET", path: path) { res, err in
                if shouldClear && err == nil {
                    let clearQ = (args["tabId"] as? String).map { "?tabId=\(encodeQuery($0))" } ?? ""
                    callDino(method: "POST", path: "/console/clear\(clearQ)") { _, _ in
                        respondIfActive(res, err)
                    }
                } else {
                    respondIfActive(res, err)
                }
            }

        case "dino_network":
            var qs: [String] = []
            if let sf = args["statusFilter"] as? String { qs.append("statusFilter=\(encodeQuery(sf))") }
            if let inc = args["includeBody"] as? Bool, inc { qs.append("includeBody=true") }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(encodeQuery(tid))") }
            let path = qs.isEmpty ? "/network" : "/network?" + qs.joined(separator: "&")
            let shouldClear = (args["clear"] as? Bool) == true
            callDino(method: "GET", path: path) { res, err in
                if shouldClear && err == nil {
                    let clearQ = (args["tabId"] as? String).map { "?tabId=\(encodeQuery($0))" } ?? ""
                    callDino(method: "POST", path: "/network/clear\(clearQ)") { _, _ in
                        respondIfActive(res, err)
                    }
                } else {
                    respondIfActive(res, err)
                }
            }

        case "dino_downloads":
            var path = "/downloads"
            if let limit = args["limit"] as? Int {
                path += "?limit=\(limit)"
            }
            callDino(method: "GET", path: path) { res, err in
                respondIfActive(res, err)
            }

        case "dino_wait_for_download":
            callDino(method: "POST", path: "/downloads/wait", body: args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_storage":
            let op = (args["operation"] as? String) ?? "get"
            let method = op == "set" ? "POST" : (op == "clear" ? "DELETE" : "GET")
            var qs: [String] = []
            if let tabId = args["tabId"] as? String, !tabId.isEmpty {
                qs.append("tabId=\(encodeQuery(tabId))")
            }
            if let t = args["type"] as? String, !t.isEmpty {
                qs.append("type=\(encodeQuery(t))")
            }
            if let raw = args["raw"] as? Bool, raw {
                qs.append("raw=true")
            }
            let q = qs.isEmpty ? "" : "?" + qs.joined(separator: "&")
            callDino(method: method, path: "/storage\(q)", body: method == "GET" ? nil : args) { res, err in
                respondIfActive(res, err)
            }

        case "dino_route":
            let action = (args["action"] as? String)?.lowercased() ?? "list"
            var q = ""
            if let tid = args["tabId"] as? String, !tid.isEmpty {
                q = "?tabId=\(encodeQuery(tid))"
            }
            if action == "list" {
                callDino(method: "GET", path: "/route\(q)") { res, err in respondIfActive(res, err) }
            } else if action == "clear" {
                callDino(method: "DELETE", path: "/route\(q)") { res, err in respondIfActive(res, err) }
            } else {
                callDino(method: "POST", path: "/route", body: args) { res, err in respondIfActive(res, err) }
            }

        case "dino_playbook":
            let action = (args["action"] as? String)?.lowercased() ?? "list"
            switch action {
            case "record":
                callDino(method: "POST", path: "/playbook/record", body: args) { res, err in respondIfActive(res, err) }
            case "stop":
                callDino(method: "POST", path: "/playbook/stop", body: args) { res, err in respondIfActive(res, err) }
            case "replay":
                callDino(method: "POST", path: "/playbook/replay", body: args) { res, err in respondIfActive(res, err) }
            case "export":
                let name = (args["name"] as? String) ?? ""
                callDino(method: "GET", path: "/playbook/export?name=\(encodeQuery(name))") { res, err in respondIfActive(res, err) }
            case "delete":
                callDino(method: "DELETE", path: "/playbook", body: args) { res, err in respondIfActive(res, err) }
            default:
                callDino(method: "GET", path: "/playbook/list") { res, err in respondIfActive(res, err) }
            }

        case "dino_session":
            let action = (args["action"] as? String)?.lowercased() ?? "export"
            if action == "import" {
                callDino(method: "POST", path: "/session/import", body: args) { res, err in respondIfActive(res, err) }
            } else {
                callDino(method: "POST", path: "/session/export", body: args) { res, err in respondIfActive(res, err) }
            }

        default:
            sendError(id: id, code: -32601, message: "Unknown tool: \(name)")
        }
    }

    private static func handleResourceRead(uri: String, id: Any?) {
        let endpoint: String
        switch uri {
        case "dino://tabs":
            endpoint = "/tabs"
        case "dino://console":
            endpoint = "/console"
        case "dino://network":
            endpoint = "/network"
        case "dino://status":
            endpoint = "/status"
        default:
            sendError(id: id, code: -32602, message: "Resource not found: \(uri)")
            return
        }

        let (data, _, statusCode, error) = callDinoTransport(method: "GET", path: endpoint)
        if let error = error {
            sendError(id: id, code: -32603, message: error)
            return
        }
        if statusCode >= 400 {
            let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(statusCode)"
            sendError(id: id, code: -32603, message: msg)
            return
        }
        let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let result: [String: Any] = [
            "contents": [
                [
                    "uri": uri,
                    "mimeType": "application/json",
                    "text": text
                ]
            ]
        ]
        sendResponse(id: id, result: result)
    }

    private static func handlePromptGet(name: String, args: [String: String], id: Any?) {
        guard name == "dino_browser_task" else {
            sendError(id: id, code: -32602, message: "Unknown prompt: \(name)")
            return
        }
        let task = args["task"] ?? "Navigate and complete task"
        let promptText = """
        You are driving Dino, a fast, lightweight native macOS browser engine.
        To accomplish this task efficiently:
        1. Call `dino_status` or `dino_tabs` to inspect the browser state.
        2. Navigate using `dino_navigate`.
        3. Use `dino_snapshot` with a limit (e.g. limit: 50) or `dino_find` to locate target elements.
        4. Perform actions using `dino_action` with target element references (e.g. e5).
        5. Verify outcomes using `dino_wait` or snapshot before finishing.

        Current task: \(task)
        """
        let result: [String: Any] = [
            "description": "Instruct an AI agent on how to use Dino's token-efficient driver to navigate and complete web automation tasks",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        "type": "text",
                        "text": promptText
                    ]
                ]
            ]
        ]
        sendResponse(id: id, result: result)
    }

    // MARK: - Unified IPC Transport (Local POSIX Unix Socket with Loopback HTTP Fallback)

    private static func callDinoTransport(method: String, path: String, body: [String: Any]? = nil) -> (Data?, String?, Int, String?) {
        let bodyData = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let sock = DinoUnixSocketBridge.defaultSocketPath

        // 1. First attempt fast local POSIX AF_UNIX domain socket (~/.dino/dino.sock)
        if let resp = DinoCLIClient.sendUnixSocketRequest(method: method, path: path, body: bodyData, socketPath: sock, timeoutSeconds: 30) {
            let contentType = resp.headers["content-type"] ?? resp.headers["Content-Type"]
            return (resp.body, contentType, resp.statusCode, nil)
        }

        // 2. Loopback HTTP fallback (:9222)
        let p = UInt16(port)
        if let resp = DinoCLIClient.sendHTTPRequest(method: method, path: path, body: bodyData, port: p, timeoutSeconds: 30) {
            let contentType = resp.headers["content-type"] ?? resp.headers["Content-Type"]
            return (resp.body, contentType, resp.statusCode, nil)
        }

        return (nil, nil, 0, "Could not connect to Dino browser engine at \(sock) or http://127.0.0.1:\(port). Dino browser is not currently running. Please launch Dino to enable automation.")
    }

    private static func callDino(method: String, path: String, body: [String: Any]? = nil, completion: @escaping (Any?, String?) -> Void) {
        let (data, _, statusCode, error) = callDinoTransport(method: method, path: path, body: body)
        if let error = error {
            completion(nil, error)
            return
        }
        guard let data = data else {
            completion(nil, "Empty response from Dino")
            return
        }
        let parsed = try? JSONSerialization.jsonObject(with: data)
        if statusCode >= 400 {
            if let dict = parsed as? [String: Any] {
                let errMsg = (dict["error"] as? String) ?? (dict["message"] as? String) ?? "HTTP \(statusCode)"
                completion(dict, errMsg)
            } else {
                completion(nil, String(data: data, encoding: .utf8) ?? "HTTP \(statusCode)")
            }
            return
        }
        if let json = parsed {
            completion(json, nil)
        } else if let text = String(data: data, encoding: .utf8) {
            completion(text, nil)
        } else {
            completion(nil, "Unparseable response")
        }
    }

    private static func callDinoRaw(method: String, path: String, body: [String: Any]? = nil, completion: @escaping (Data?, String?, Int, String?) -> Void) {
        let (data, contentType, statusCode, error) = callDinoTransport(method: method, path: path, body: body)
        completion(data, contentType, statusCode, error)
    }

    private static func respondTool(id: Any?, res: Any?, error: String?) {
        if let error = error {
            if let dict = res as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]),
               let str = String(data: data, encoding: .utf8) {
                sendToolText(id: id, text: str, isError: true)
            } else {
                sendToolText(id: id, text: error, isError: true)
            }
            return
        }
        if let dict = res as? [String: Any] {
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]),
               let str = String(data: data, encoding: .utf8) {
                sendToolText(id: id, text: str, isError: dict["success"] as? Bool == false)
                return
            }
        }
        sendToolText(id: id, text: "\(res ?? "")", isError: false)
    }

    private static func sendToolText(id: Any?, text: String, isError: Bool = false) {
        let result: [String: Any] = [
            "content": [
                [
                    "type": "text",
                    "text": text
                ]
            ],
            "isError": isError
        ]
        sendResponse(id: id, result: result)
    }

    private static func sendResponse(id: Any?, result: Any) {
        var msg: [String: Any] = [
            "jsonrpc": "2.0",
            "result": result
        ]
        if let id = id { msg["id"] = id }
        outputJSON(msg)
    }

    private static func sendError(id: Any?, code: Int, message: String) {
        var msg: [String: Any] = [
            "jsonrpc": "2.0",
            "error": [
                "code": code,
                "message": message
            ]
        ]
        if let id = id { msg["id"] = id }
        outputJSON(msg)
    }

    private static let stdoutLock = NSLock()

    nonisolated(unsafe) static var outputSink: ((Data) -> Void)?

    private static func outputJSON(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        var out = data
        out.append(UInt8(ascii: "\n"))
        if let sink = outputSink {
            sink(out)
            return
        }
        stdoutLock.lock()
        defer { stdoutLock.unlock() }
        FileHandle.standardOutput.write(out)
    }

    // MARK: - Tool Definitions Manifest
    private static let toolsManifest: [[String: Any]] = [
        [
            "name": "dino_status",
            "description": "Check if Dino browser engine is active, get version, tab counts, active page info, and engine capabilities.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_tabs",
            "description": "List all open tabs in Dino with their ID, title, URL, active state, and loading status.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_new_tab",
            "description": "Open a new tab in Dino. Optionally provide a URL to load immediately.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "url": ["type": "string", "description": "URL to navigate to (optional)"],
                    "select": ["type": "boolean", "description": "Whether to switch to the new tab immediately (default true)"],
                    "isIncognito": ["type": "boolean", "description": "Open as incognito / private tab (default false)"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_switch_tab",
            "description": "Switch the active focused tab in Dino by tab ID.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Tab UUID string"]
                ] as [String: Any],
                "required": ["id"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_close_tab",
            "description": "Close a tab in Dino by tab ID.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Tab UUID string"]
                ] as [String: Any],
                "required": ["id"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_navigate",
            "description": "Navigate the active tab to a new URL, or navigate browser history (back, forward, reload).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "url": ["type": "string", "description": "Complete destination URL (e.g. https://github.com)"],
                    "action": [
                        "type": "string",
                        "enum": ["url", "back", "forward", "reload"],
                        "description": "Navigation action. If not specified, defaults to 'url'."
                    ] as [String: Any],
                    "allowLocalFiles": [
                        "type": "boolean",
                        "description": "Explicitly allow navigation to file:// URLs (default false)"
                    ],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_snapshot",
            "description": "Capture a token-optimized semantic perception tree (typically 300–1,200 tokens depending on page density, vs 50k–100k+ raw HTML). Extracts visible interactive elements, semantic headings (h1-h3), text content (list items, paragraphs, table cells), and images across light and Shadow DOM with assigned IDs ([e1], [e2], ...), bounding coordinates, tag names, roles, accessible text, image src URLs, and occlusion states.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "limit": ["type": "number", "description": "Maximum number of elements to include in semantic tree (default 100)"],
                    "offset": ["type": "number", "description": "Starting offset for element pagination in dense pages (default 0)"],
                    "viewportOnly": ["type": "boolean", "description": "When true, only include elements currently inside the visible viewport"],
                    "includeText": ["type": "boolean", "description": "When true (default), include non-interactive text content (li, p, td, th) for outcome verification"],
                    "role": ["type": "string", "description": "Optional filter: match elements by role or tag (e.g. 'button', 'input', 'heading')"],
                    "text": ["type": "string", "description": "Optional filter: case-insensitive substring match against element text/value/label"],
                    "target": ["type": "string", "description": "CSS selector or element ID (e.g. '#modal', 'e5') to scope snapshot perception to that subtree"],
                    "depth": ["type": "number", "description": "Maximum tree depth relative to target/root (e.g. 1 for direct children, 2 for grandchildren)"],
                    "track": ["type": "boolean", "description": "Track element mutations across snapshots. Tags new elements with [NEW] and returns mutation counts"],
                    "mode": ["type": "string", "enum": ["text", "json"], "description": "Perception output format. 'text' returns compact markdown summary (~20 tokens/el, ~700 tokens full page, recommended); 'json' returns raw AST array (~110 tokens/el, clamped to 250 unless unrestricted: true) (default: 'text')"] as [String: Any],
                    "unrestricted": ["type": "boolean", "description": "When true, bypasses the 250 element limit in JSON mode (caution: dense pages can consume 100k+ tokens; prefer mode: 'text')"],
                    "tabId": ["type": "string", "description": "Optional tab UUID to inspect instead of the active tab"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_action",
            "description": "Execute an atomic interaction in the active tab (click, right_click, context_menu, hover, type, clear, press key chord, selectOption, scroll, drag, highlight, upload). Best used with elementId from dino_snapshot (e.g. 'e1') or CSS selector fallback. Supports element-to-element drag via toElementId. Fully compatible with React controlled components.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "type": [
                        "type": "string",
                        "enum": ["click", "dblclick", "right_click", "context_menu", "hover", "type", "clear", "press", "selectOption", "scroll", "drag", "highlight", "upload", "native_click", "native_right_click", "native_context_menu", "native_hover", "native_type", "native_press", "native_drag"],
                        "description": "Type of action to execute"
                    ] as [String: Any],
                    "elementId": ["type": "string", "description": "Target element ID from dino_snapshot (e.g. 'e1', 'e2', or subframe 'f1:e1')"],
                    "target": ["type": "string", "description": "Alias for elementId or CSS selector"],
                    "selector": ["type": "string", "description": "CSS selector fallback if elementId is not used (e.g. '.todo-list li .toggle')"],
                    "toElementId": ["type": "string", "description": "Destination element ID from dino_snapshot (e.g. 'e8') for element-to-element drag without manual coordinates"],
                    "toTarget": ["type": "string", "description": "Destination element ID or CSS selector for drag action"],
                    "text": ["type": "string", "description": "Text to enter (for 'type' action) or key name / chord (for 'press' action, e.g. 'Enter', 'Meta+A')"],
                    "clear": ["type": "boolean", "description": "When true, clears the input field before typing"],
                    "modifiers": ["type": "array", "items": ["type": "string"], "description": "Optional keyboard modifiers for press/click (e.g. ['Shift', 'Meta'])"] as [String: Any],
                    "native": [
                        "type": "boolean",
                        "description": "Dispatch native AppKit/CoreGraphics hardware input (sets isTrusted: true for Canvas, WebGL, Monaco, and verification sliders)"
                    ],
                    "paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Array of local file paths (absolute or tilde ~/...) to upload (for 'upload' action)"
                    ] as [String: Any],
                    "optionValue": ["type": "string", "description": "Option value to choose for 'selectOption'"],
                    "optionText": ["type": "string", "description": "Option visible text to choose for 'selectOption'"],
                    "x": ["type": "number", "description": "Viewport X coordinate fallback"],
                    "y": ["type": "number", "description": "Viewport Y coordinate fallback"],
                    "toX": ["type": "number", "description": "Destination X coordinate for drag action (if toElementId is not used)"],
                    "toY": ["type": "number", "description": "Destination Y coordinate for drag action (if toElementId is not used)"],
                    "scrollDeltaY": ["type": "number", "description": "Pixels to scroll down (positive) or up (negative) for 'scroll'"],
                    "scrollDeltaX": ["type": "number", "description": "Pixels to scroll right (positive) or left (negative) for 'scroll'"],
                    "direction": ["type": "string", "enum": ["up", "down", "left", "right"], "description": "Scroll direction fallback"] as [String: Any],
                    "amount": ["type": "number", "description": "Pixels to scroll for direction fallback"],
                    "force": ["type": "boolean", "description": "When true, bypass occlusion check and click target directly even if covered by an overlay"],
                    "submit": ["type": "boolean", "description": "When true, submit form or press Enter after typing"],
                    "blur": ["type": "boolean", "description": "When true, blur element after typing to trigger commit"],
                    "key": ["type": "string", "description": "Key name or chord to press (e.g. 'Enter', 'Tab', 'Escape', 'Meta+A')"],
                    "dialogPolicy": [
                        "type": "string",
                        "enum": ["accept", "dismiss", "wait"],
                        "description": "Optional dialog response policy to apply before executing action ('accept', 'dismiss', or 'wait' to hold)"
                    ] as [String: Any],
                    "dialogResponse": ["type": "string", "description": "Optional default response string for prompt dialogs"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "required": ["type"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_upload",
            "description": "Upload one or more local files to a file input, upload dropzone, or label on the active page without triggering modal system dialogs.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "elementId": ["type": "string", "description": "Element reference from dino_snapshot (e.g. 'e1') or CSS selector of the file input/button"],
                    "paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Array of local file paths (absolute or tilde ~/...) to upload"
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "required": ["elementId", "paths"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_find",
            "description": "Quickly locates a single interactive element ref (e.g. 'e5') matching a role, text, or selector in ~15 tokens, avoiding the token cost of a full page snapshot.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "role": ["type": "string", "description": "ARIA role filter (e.g. 'button', 'textbox', 'searchbox', 'link')"],
                    "text": ["type": "string", "description": "Substring match against element text, value, or placeholder"],
                    "selector": ["type": "string", "description": "CSS selector to locate element"],
                    "viewportOnly": ["type": "boolean", "description": "Only consider elements currently inside viewport"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_extensions",
            "description": "List installed WebExtensions in Dino, inspect their status and declared permissions, or toggle them enabled/disabled.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["list", "toggle", "enable", "disable"],
                        "description": "Action to perform. Default: 'list'."
                    ] as [String: Any],
                    "id": ["type": "string", "description": "Extension ID to enable, disable, or toggle"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_wait",
            "description": "Wait for page settlement, DOM mutation stability, a specific CSS selector, dynamic text to appear, element state change, URL pattern, network requests to become idle, navigation to complete, or a timeout before continuing execution.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "mode": [
                        "type": "string",
                        "enum": ["auto", "stability", "selector", "text", "state", "timeout", "networkidle", "navigation", "url"],
                        "description": "Wait mode. Default: 'auto' (automatically checks navigation, inflight network requests, selector readiness, and DOM mutation stability)."
                    ] as [String: Any],
                    "selector": ["type": "string", "description": "CSS selector to wait for (if provided, auto-wait also verifies element readiness)"],
                    "text": ["type": "string", "description": "Text substring to wait for on page or inside selector (used for 'text' mode)"],
                    "state": [
                        "type": "string",
                        "enum": ["visible", "hidden", "enabled", "disabled", "checked", "unchecked", "focused"],
                        "description": "Element state to wait for on selector (used for 'state' mode)"
                    ] as [String: Any],
                    "urlPattern": ["type": "string", "description": "Substring or regex pattern to wait for in active URL (for 'navigation' or 'url' mode)"],
                    "quietMs": ["type": "number", "description": "Milliseconds of DOM mutation silence required for 'stability' (default: 250)"],
                    "timeoutMs": ["type": "number", "description": "Maximum milliseconds to wait before timing out (default: 5000)"],
                    "durationMs": ["type": "number", "description": "Duration in milliseconds for 'timeout' mode (default: 1000)"],
                    "idleMs": ["type": "number", "description": "Milliseconds of network silence required for 'networkidle' (default: 500)"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_cookies",
            "description": "Inspect, set, or clear session cookies in the active browser session for authentication and state management.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["get", "set", "clear"],
                        "description": "Cookie operation (default: get)"
                    ] as [String: Any],
                    "allDomains": ["type": "boolean", "description": "When true, inspect or clear cookies across all domains, not just the active tab domain"],
                    "name": ["type": "string", "description": "Cookie name (for 'set')"],
                    "value": ["type": "string", "description": "Cookie value (for 'set')"],
                    "domain": ["type": "string", "description": "Domain name for the cookie"],
                    "path": ["type": "string", "description": "Path for the cookie (default: '/')"],
                    "isSecure": ["type": "boolean", "description": "Secure cookie flag"],
                    "isHTTPOnly": ["type": "boolean", "description": "HTTP-only cookie flag"],
                    "expires": ["type": "number", "description": "Unix timestamp in seconds when the cookie expires"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_screenshot",
            "description": "Capture a GPU screenshot of the active tab. Set labeled=true to overlay numbered element badges [1], [2]. Set elementId (e.g. 'e2') or clip to crop to a specific element or region for cheaper vision tokens.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "labeled": ["type": "boolean", "description": "If true, renders vision-grounding element number badges over interactive nodes"],
                    "somCrop": ["type": "boolean", "description": "Auto-crop to semantic container or modal"],
                    "fullPage": ["type": "boolean", "description": "Capture full scrollable page dimensions"],
                    "scale": ["type": "number", "description": "Image resize scale factor"],
                    "elementId": ["type": "string", "description": "Optional element ID from dino_snapshot to crop screenshot to (e.g. 'e2')"],
                    "clip": [
                        "type": "object",
                        "properties": [
                            "x": ["type": "number"],
                            "y": ["type": "number"],
                            "width": ["type": "number"],
                            "height": ["type": "number"]
                        ] as [String: Any],
                        "required": ["x", "y", "width", "height"],
                        "description": "Optional viewport coordinates rectangle to crop screenshot to"
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_evaluate",
            "description": "Evaluate an arbitrary JavaScript expression in the active tab and return the output.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "script": ["type": "string", "description": "JavaScript code to execute"],
                    "world": [
                        "type": "string",
                        "enum": ["page", "isolated"],
                        "description": "Execution context world (default: isolated)"
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "required": ["script"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_dialog",
            "description": "Inspect the last JavaScript dialog (alert/confirm/prompt) or configure response policy ('accept' | 'dismiss' | 'wait').",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "policy": [
                        "type": "string",
                        "enum": ["accept", "dismiss", "wait"],
                        "description": "Response policy for JavaScript dialogs ('accept', 'dismiss', or 'wait' to hold for inspection; default 'dismiss')"
                    ] as [String: Any],
                    "action": [
                        "type": "string",
                        "enum": ["accept", "dismiss"],
                        "description": "Immediate resolution action for any currently waiting dialog ('accept' | 'dismiss')"
                    ] as [String: Any],
                    "response": ["type": "string", "description": "Default text response for window.prompt dialogs"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_console",
            "description": "Inspect recent console log messages (log, warn, error) emitted by the page. Useful for diagnosing frontend issues without blind waits.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "clear": ["type": "boolean", "description": "When true, clears the console log buffer after reading (default: false)"],
                    "level": ["type": "string", "enum": ["all", "log", "warn", "error"], "description": "Filter by log level (default: all)"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_network",
            "description": "Inspect recent HTTP network requests (fetch/XHR) executed by the page, including methods, URLs, status codes, latencies, and errors.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "clear": ["type": "boolean", "description": "When true, clears the network log buffer after reading (default: false)"],
                    "statusFilter": ["type": "string", "enum": ["all", "errors", "success"], "description": "Filter requests (default: all)"] as [String: Any],
                    "includeBody": ["type": "boolean", "description": "Include captured response bodies (default: false)"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_downloads",
            "description": "List recent file downloads initiated in Dino browser, showing destination paths, sizes, and states.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "limit": ["type": "integer", "description": "Maximum number of recent downloads to return (default: 20)"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_wait_for_download",
            "description": "Wait for an active or impending file download to complete, returning the local disk path, file size, and SHA-256 checksum.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "timeoutMs": ["type": "integer", "description": "Maximum time to wait in milliseconds (default: 15000)"],
                    "since": ["type": "string", "description": "Optional ISO8601 timestamp; returns any download completed after this time"],
                    "filename": ["type": "string", "description": "Optional filename substring to wait for"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_storage",
            "description": "Inspect, set, or clear web storage (localStorage, sessionStorage) and cookies.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "operation": [
                        "type": "string",
                        "enum": ["get", "set", "clear"],
                        "description": "Storage operation to perform (default: 'get')"
                    ] as [String: Any],
                    "type": [
                        "type": "string",
                        "enum": ["all", "localStorage", "sessionStorage", "cookies"],
                        "description": "Storage partition to read, set, or clear (default: 'all')"
                    ] as [String: Any],
                    "key": ["type": "string", "description": "Single storage key (for 'set' or targeted 'clear')"],
                    "value": ["type": "string", "description": "Single storage value (for 'set' with 'key')"],
                    "raw": ["type": "boolean", "description": "Disable sensitive secret redaction when inspecting storage"],
                    "tabId": [
                        "type": "string",
                        "description": "Optional target tab UUID"
                    ],
                    "localStorage": [
                        "type": "object",
                        "description": "Key-value dictionary to set in localStorage"
                    ],
                    "sessionStorage": [
                        "type": "object",
                        "description": "Key-value dictionary to set in sessionStorage"
                    ]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_diff",
            "description": "Compute DOM mutation diff since last snapshot (~26 tokens).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "viewportOnly": ["type": "boolean", "description": "Limit diff to viewport elements"],
                    "mode": ["type": "string", "enum": ["text", "json"], "description": "Output format"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_extract",
            "description": "Extract structured tables, lists, links, or article content cleanly from the active page.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "selector": ["type": "string", "description": "Optional CSS selector scoping extraction"],
                    "target": ["type": "string", "description": "Alias for selector"],
                    "mode": ["type": "string", "enum": ["auto", "table", "list", "links", "article", "markdown"], "description": "Extraction mode"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_pdf",
            "description": "Export the active page as PDF and return base64 bytes.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "clip": [
                        "type": "object",
                        "properties": [
                            "x": ["type": "number"],
                            "y": ["type": "number"],
                            "width": ["type": "number"],
                            "height": ["type": "number"]
                        ] as [String: Any]
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_route",
            "description": "Block, mock, list, or clear intercepted network routes on a tab.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["list", "block", "mock", "clear"], "description": "Route operation"] as [String: Any],
                    "pattern": ["type": "string", "description": "URL pattern to block or mock"],
                    "status": ["type": "integer", "description": "Mock HTTP status code"],
                    "body": ["type": ["string", "object"], "description": "Mock response body"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_playbook",
            "description": "Record, stop, replay, list, export, or delete repeatable browser action playbooks.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["list", "record", "stop", "replay", "export", "delete"], "description": "Playbook operation"] as [String: Any],
                    "name": ["type": "string", "description": "Playbook name"],
                    "variables": ["type": "object", "description": "Template substitution parameters for replay"],
                    "actions": ["type": "array", "description": "Inline action list for replay"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_session",
            "description": "Export or import browser cookies and localStorage session state.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["export", "import"], "description": "Session operation"] as [String: Any],
                    "cookies": ["type": "array", "description": "Cookies array to import"],
                    "origins": ["type": "array", "description": "Origin localStorage array to import"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ]
    ]

    // MARK: - MCP Resources Manifest
    private static let resourcesManifest: [[String: Any]] = [
        [
            "uri": "dino://tabs",
            "name": "Open Tabs",
            "description": "List of open tabs and their active states, URLs, and titles",
            "mimeType": "application/json"
        ],
        [
            "uri": "dino://console",
            "name": "Console Logs",
            "description": "Recent console log, warning, and error messages from the active tab",
            "mimeType": "application/json"
        ],
        [
            "uri": "dino://network",
            "name": "Network Activity",
            "description": "Recent HTTP and XHR network requests in the active tab",
            "mimeType": "application/json"
        ],
        [
            "uri": "dino://status",
            "name": "Dino Engine Status",
            "description": "Dino browser engine and daemon health status and capabilities",
            "mimeType": "application/json"
        ]
    ]

    // MARK: - MCP Prompts Manifest
    private static let promptsManifest: [[String: Any]] = [
        [
            "name": "dino_browser_task",
            "description": "Instruct an AI agent on how to use Dino's token-efficient driver to navigate and complete web automation tasks",
            "arguments": [
                [
                    "name": "task",
                    "description": "Goal or description of what to perform in the browser",
                    "required": true
                ]
            ]
        ]
    ]
}
