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

    final class RequestState: @unchecked Sendable {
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

    static let workQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "dino.mcp.worker"
        q.maxConcurrentOperationCount = 8
        return q
    }()
    static let inflightLock = NSLock()
    static var inflightRequests: [String: RequestState] = [:]


    static let stdoutLock = NSLock()

    nonisolated(unsafe) static var outputSink: ((Data) -> Void)?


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
        let home = DinoVersion.homeDirectoryURL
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
                if id != nil {
                    sendError(id: id, code: -32602, message: "Invalid params: missing tool 'name'")
                }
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
                if id != nil {
                    sendError(id: id, code: -32602, message: "Invalid params: missing prompt 'name'")
                }
                return
            }
            var promptArgs: [String: String] = [:]
            if let rawArgs = params["arguments"] as? [String: Any] {
                for (k, v) in rawArgs { promptArgs[k] = "\(v)" }
            }
            handlePromptGet(name: promptName, args: promptArgs, id: id)

        default:
            if id != nil {
                sendError(id: id, code: -32601, message: "Method not found: \(method)")
            }
        }
    }

    static func executeTool(name: String, args: [String: Any], id: Any?, requestState: RequestState? = nil) {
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
            if let m = args["mode"] as? String { qs.append("mode=\(URLParser.encodeQueryComponent(m))") }
            if let r = args["role"] as? String { qs.append("role=\(URLParser.encodeQueryComponent(r))") }
            if let txt = args["text"] as? String { qs.append("text=\(URLParser.encodeQueryComponent(txt))") }
            if let tgt = args["target"] as? String { qs.append("target=\(URLParser.encodeQueryComponent(tgt))") }
            if let d = args["depth"] as? Int { qs.append("depth=\(d)") }
            if let trk = args["track"] as? Bool, trk { qs.append("track=true") }
            if let t = args["tabId"] as? String { qs.append("tabId=\(URLParser.encodeQueryComponent(t))") }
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
                let requestedMode = (args["mode"] as? String)?.lowercased()
                if requestedMode == "json" || requestedMode == "full" {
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
                let urlStr = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: dict["url"] as? String ?? ""))
                let title = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: dict["title"] as? String ?? ""))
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
            if let dom = args["domain"] as? String, !dom.isEmpty { qs.append("domain=\(URLParser.encodeQueryComponent(dom))") }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(URLParser.encodeQueryComponent(tid))") }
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
            if let el = args["elementId"] as? String { qs.append("elementId=\(URLParser.encodeQueryComponent(el))") }
            if let clip = args["clip"] as? [String: Any],
               let x = clip["x"], let y = clip["y"], let w = clip["width"], let h = clip["height"] {
                qs.append("clip=\(x),\(y),\(w),\(h)")
            }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(URLParser.encodeQueryComponent(tid))") }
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
                    qs = "?tabId=\(URLParser.encodeQueryComponent(tid))"
                }
                callDino(method: "GET", path: "/dialog\(qs)") { res, err in
                    respondIfActive(res, err)
                }
            }

        case "dino_console":
            var qs: [String] = []
            if let lvl = args["level"] as? String { qs.append("level=\(URLParser.encodeQueryComponent(lvl))") }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(URLParser.encodeQueryComponent(tid))") }
            let path = qs.isEmpty ? "/console" : "/console?" + qs.joined(separator: "&")
            let shouldClear = (args["clear"] as? Bool) == true
            callDino(method: "GET", path: path) { res, err in
                if shouldClear && err == nil {
                    let clearQ = (args["tabId"] as? String).map { "?tabId=\(URLParser.encodeQueryComponent($0))" } ?? ""
                    callDino(method: "POST", path: "/console/clear\(clearQ)") { _, _ in
                        respondIfActive(res, err)
                    }
                } else {
                    respondIfActive(res, err)
                }
            }

        case "dino_network":
            var qs: [String] = []
            if let sf = args["statusFilter"] as? String { qs.append("statusFilter=\(URLParser.encodeQueryComponent(sf))") }
            if let inc = args["includeBody"] as? Bool, inc { qs.append("includeBody=true") }
            if let tid = args["tabId"] as? String { qs.append("tabId=\(URLParser.encodeQueryComponent(tid))") }
            let path = qs.isEmpty ? "/network" : "/network?" + qs.joined(separator: "&")
            let shouldClear = (args["clear"] as? Bool) == true
            callDino(method: "GET", path: path) { res, err in
                if shouldClear && err == nil {
                    let clearQ = (args["tabId"] as? String).map { "?tabId=\(URLParser.encodeQueryComponent($0))" } ?? ""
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
            let rawType = (args["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lowerType = rawType.lowercased()
            if op == "set", lowerType == "cookies" || lowerType == "cookie" {
                var cookieBody: [String: Any] = [:]
                if let key = args["key"] as? String { cookieBody["name"] = key }
                if let val = args["value"] as? String { cookieBody["value"] = val }
                if let domain = args["domain"] as? String { cookieBody["domain"] = domain }
                if let path = args["path"] as? String { cookieBody["path"] = path }
                if let tid = args["tabId"] as? String { cookieBody["tabId"] = tid }
                callDino(method: "POST", path: "/cookies", body: cookieBody) { res, err in
                    respondIfActive(res, err)
                }
                return
            }
            let method = op == "set" ? "POST" : (op == "clear" ? "DELETE" : "GET")
            var qs: [String] = []
            if let tabId = args["tabId"] as? String, !tabId.isEmpty {
                qs.append("tabId=\(URLParser.encodeQueryComponent(tabId))")
            }
            if !lowerType.isEmpty {
                let normType = lowerType == "localstorage" ? "local" : (lowerType == "sessionstorage" ? "session" : rawType)
                qs.append("type=\(URLParser.encodeQueryComponent(normType))")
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
                q = "?tabId=\(URLParser.encodeQueryComponent(tid))"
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
                callDino(method: "GET", path: "/playbook/export?name=\(URLParser.encodeQueryComponent(name))") { res, err in respondIfActive(res, err) }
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

    static func handleResourceRead(uri: String, id: Any?) {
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

    static func handlePromptGet(name: String, args: [String: String], id: Any?) {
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

}
