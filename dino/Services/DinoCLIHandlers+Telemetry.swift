//
//  DinoCLIHandlers+Telemetry.swift
//  dino
//

import Foundation
import Darwin

extension DinoCLIClient {
    static func handleEval(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard !args.positionals.isEmpty else {
            emitError("dino eval: JavaScript expression required (e.g. 'dino eval \"document.title\"')")
            throw CLIExitError(code: 1)
        }

        let expr = args.positionals.joined(separator: " ")
        let world = args.stringOption(["--world"]) ?? "isolated"

        var bodyObj: [String: Any] = [
            "expression": expr,
            "world": world
        ]
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino eval: serialization failed")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/evaluate", body: bodyData, socketPath: socketPath, port: port)
        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino eval: \(errMsg)")
            throw CLIExitError(code: 1)
        }

        guard let json = resp.jsonObject else {
            emitOutput(resp.bodyString)
            return
        }

        if let success = json["success"] as? Bool, !success {
            let errMsg = (json["error"] as? String) ?? "Evaluation failed"
            let code = (json["code"] as? String) ?? "EVAL_ERROR"
            emitError("dino eval: [\(code)] \(errMsg)")
            throw CLIExitError(code: 1)
        }
        if let errMsg = json["error"] as? String {
            let code = (json["code"] as? String) ?? "EVAL_ERROR"
            emitError("dino eval: [\(code)] \(errMsg)")
            throw CLIExitError(code: 1)
        }

        if let isUndef = json["isUndefined"] as? Bool, isUndef {
            emitOutput("undefined")
            return
        }
        if let isNull = json["isNull"] as? Bool, isNull {
            emitOutput("null")
            return
        }

        if let resultVal = json["result"] {
            emitOutput(Self.formatEvalResult(resultVal))
        }
        return
    }

    /// Formats a decoded JSON `/evaluate` result value without conflating NSNumber booleans with 1/0.
    static func formatEvalResult(_ resultVal: Any) -> String {
        if let s = resultVal as? String {
            return s
        } else if let num = resultVal as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        } else if JSONSerialization.isValidJSONObject(resultVal),
                  let d = try? JSONSerialization.data(withJSONObject: resultVal, options: [.prettyPrinted]),
                  let pretty = String(data: d, encoding: .utf8) {
            return pretty
        } else if resultVal is NSNull {
            return "null"
        }
        return "\(resultVal)"
    }

    static func handleConsole(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryParts: [String] = []
        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        if let tid = resolvedTid {
            queryParts.append("tabId=\(encodeQueryComponent(tid))")
        }
        let level = args.stringOption(["--level", "-l"]) ?? args.positionals.first
        if let lvl = level, !lvl.isEmpty {
            queryParts.append("level=\(encodeQueryComponent(lvl.lowercased()))")
        }
        let shouldClear = args.boolFlag(["--clear", "-c"])
        let q = queryParts.isEmpty ? "" : "?" + queryParts.joined(separator: "&")
        let resp = try request(method: "GET", path: "/console\(q)", socketPath: socketPath, port: port)
        guard resp.statusCode == 200, let json = resp.jsonObject else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino console: \(errMsg)")
            throw CLIExitError(code: 1)
        }
        if shouldClear {
            let clearQ = resolvedTid.map { "?tabId=\(encodeQueryComponent($0))" } ?? ""
            _ = try? request(method: "POST", path: "/console/clear\(clearQ)", socketPath: socketPath, port: port)
        }
        if args.boolFlag(["--json", "-j"]) {
            emitOutput(resp.bodyString)
            return
        }
        guard let entries = json["entries"] as? [[String: Any]], !entries.isEmpty else {
            emitOutput("No console entries")
            return
        }
        let lines = entries.map { e in
            let lvl = (e["level"] as? String)?.uppercased() ?? "LOG"
            let msg = e["message"] as? String ?? ""
            return "[\(lvl)] \(msg)"
        }
        emitOutput(DinoDOMSanitizer.wrapUntrusted(lines.joined(separator: "\n"), source: "console"))
        return
    }

    static func handleNetwork(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryParts: [String] = []
        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        if let tid = resolvedTid {
            queryParts.append("tabId=\(encodeQueryComponent(tid))")
        }
        let filter = args.stringOption(["--filter", "-f"]) ?? args.positionals.first
        if let f = filter, !f.isEmpty {
            queryParts.append("statusFilter=\(encodeQueryComponent(f))")
        }
        let shouldClear = args.boolFlag(["--clear", "-c"])
        let showBody = args.boolFlag(["--body", "-b"]) || args.stringOption(["--body", "-b"]) != nil
        if showBody || args.boolFlag(["--json", "-j"]) {
            queryParts.append("includeBody=true")
        }
        let q = queryParts.isEmpty ? "" : "?" + queryParts.joined(separator: "&")
        let resp = try request(method: "GET", path: "/network\(q)", socketPath: socketPath, port: port)
        guard resp.statusCode == 200, let json = resp.jsonObject else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino network: \(errMsg)")
            throw CLIExitError(code: 1)
        }
        if shouldClear {
            let clearQ = resolvedTid.map { "?tabId=\(encodeQueryComponent($0))" } ?? ""
            _ = try? request(method: "POST", path: "/network/clear\(clearQ)", socketPath: socketPath, port: port)
        }
        if args.boolFlag(["--json", "-j"]) {
            emitOutput(resp.bodyString)
            return
        }
        guard let entries = json["entries"] as? [[String: Any]], !entries.isEmpty else {
            emitOutput("No network entries")
            return
        }
        let bodyFilter = args.stringOption(["--body", "-b"])
        let bodyFilterIndex = bodyFilter.flatMap { Int($0) }
        var printedCount = 0
        for (idx, e) in entries.enumerated() {
            let method = e["method"] as? String ?? "GET"
            let url = e["url"] as? String ?? ""
            if let bf = bodyFilter, !bf.isEmpty {
                if let targetIdx = bodyFilterIndex {
                    if idx != targetIdx { continue }
                } else if !url.contains(bf) {
                    continue
                }
            }
            printedCount += 1
            let status = e["status"] as? Int ?? 0
            let duration = e["durationMs"] as? Double ?? 0
            let isError = (e["isError"] as? Bool) ?? (status >= 400 || status == 0)
            let mark = isError ? "❌" : "✓"
            let body = e["body"] as? String
            let reqType = (e["type"] as? String ?? "fetch").lowercased()
            emitOutput("[\(idx)] \(mark) [\(status)] \(method) \(url) (\(String(format: "%.1f", duration))ms)")
            if showBody {
                if let bf = bodyFilter, !bf.isEmpty {
                    if let b = body, !b.isEmpty {
                        emitOutput("  Response Body:\n\(DinoDOMSanitizer.wrapUntrusted(b, source: url))\n")
                    } else if reqType == "document" {
                        emitOutput("  Response Body: (none captured — inspect document HTML via 'dino snap' or 'dino extract'; --body captures fetch/XHR responses)")
                    } else {
                        emitOutput("  Response Body: (none or binary)")
                    }
                } else if let b = body, !b.isEmpty {
                    let safeBody = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: b))
                    let preview = safeBody.count > 300 ? String(safeBody.prefix(300)) + "... [truncated, use --body <index|url> for full]" : safeBody
                    emitOutput("  Response: \(preview)")
                }
            }
        }
        if let bf = bodyFilter, !bf.isEmpty, printedCount == 0 {
            emitOutput("No network entries matching '\(bf)'")
        }
        return
    }

    static func handleDownloads(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased()
        if sub == "dir" || sub == "path" {
            let resp = try request(method: "GET", path: "/downloads", socketPath: socketPath, port: port)
            if let dir = resp.jsonObject?["downloadsDirectory"] as? String {
                emitOutput(dir)
            } else {
                emitOutput("~/.dino/downloads")
            }
            return
        }

        if sub == "wait" || args.boolFlag(["--wait", "-w"]) {
            let timeout = args.stringOption(["--timeout", "-t"]).flatMap(Int.init) ?? 15000
            var bodyObj: [String: Any] = ["timeoutMs": timeout]
            if let fn = args.stringOption(["--filename", "-f"]) ?? (args.positionals.count > 1 ? args.positionals[1] : nil) {
                bodyObj["filename"] = fn
            }
            let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let waitTimeoutSecs = max(5, (timeout / 1000) + 5)
            let resp = try request(method: "POST", path: "/downloads/wait", body: bodyData, timeoutSeconds: waitTimeoutSecs, socketPath: socketPath, port: port)
            let json = resp.jsonObject
            let ok = resp.statusCode == 200 && ((json?["success"] as? Bool) ?? true)
            guard ok, let json else {
                let errMsg = (json?["error"] as? String) ?? (json?["message"] as? String) ?? resp.bodyString
                emitError("dino downloads: \(errMsg)")
                throw CLIExitError(code: 1)
            }
            if args.boolFlag(["--json", "-j"]) {
                emitOutput(resp.bodyString)
                return
            }
            if let path = json["path"] as? String {
                emitOutput("Downloaded: \(path)")
            } else {
                emitOutput("Download finished")
            }
            return
        }

        if sub == "delete" || sub == "remove" || sub == "rm" || args.boolFlag(["--delete", "-d"]) || args.stringOption(["--delete", "-d"]) != nil {
            let target = (args.positionals.count > 1 ? args.positionals[1] : nil) ?? args.stringOption(["--delete", "-d"])
            guard let filename = target, !filename.isEmpty else {
                emitError("dino downloads delete: filename required (e.g. 'dino downloads delete file.csv')")
                throw CLIExitError(code: 1)
            }
            let bodyObj = ["filename": filename]
            let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let resp = try request(method: "DELETE", path: "/downloads", body: bodyData, socketPath: socketPath, port: port)
            guard resp.statusCode == 200 else {
                let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
                emitError("dino downloads delete: \(errMsg)")
                throw CLIExitError(code: 1)
            }
            emitOutput("Deleted download: \(filename)")
            return
        }

        if sub == "last" {
            let resp = try request(method: "GET", path: "/downloads/last", socketPath: socketPath, port: port)
            guard resp.statusCode == 200, let json = resp.jsonObject else {
                emitOutput("No downloads found")
                return
            }
            if args.boolFlag(["--json", "-j"]) {
                emitOutput(resp.bodyString)
                return
            }
            let filename = json["filename"] as? String ?? ""
            let path = json["path"] as? String ?? ""
            let size = json["size"] as? Int ?? 0
            emitOutput("Last download: \(filename) (\(size) bytes) at \(path)")
            return
        }

        // Default: list downloads
        let resp = try request(method: "GET", path: "/downloads", socketPath: socketPath, port: port)
        guard resp.statusCode == 200, let json = resp.jsonObject else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino downloads: \(errMsg)")
            throw CLIExitError(code: 1)
        }
        if args.boolFlag(["--json", "-j"]) {
            emitOutput(resp.bodyString)
            return
        }
        guard let items = json["downloads"] as? [[String: Any]], !items.isEmpty else {
            emitOutput("No downloads found")
            return
        }
        for item in items {
            let filename = item["filename"] as? String ?? ""
            let size = item["size"] as? Int ?? 0
            let path = item["path"] as? String ?? ""
            emitOutput("- \(filename) (\(size) bytes) -> \(path)")
        }
        return
    }

    static func handleToken(args: ParsedArgs) throws {
        let token = DinoAgentServer.loadOrCreateAgentToken()
        if args.boolFlag(["--header", "-H"]) {
            emitOutput("Authorization: Bearer \(token)")
        } else if args.boolFlag(["--json", "-j"]) {
            let obj: [String: Any] = [
                "token": token,
                "header": "Authorization: Bearer \(token)",
                "path": "~/.dino/agent-token"
            ]
            if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]),
               let s = String(data: data, encoding: .utf8) {
                emitOutput(s)
            } else {
                emitOutput("{\"token\":\"\(token)\"}")
            }
        } else {
            emitOutput(token)
        }
        return
    }


    static func handleHitl(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased() ?? "status"
        switch sub {
        case "status":
            var query = ""
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                query = "?tabId=\(tid)"
            }
            let resp = try request(method: "GET", path: "/hitl/status\(query)", socketPath: socketPath, port: port)
            guard resp.statusCode == 200, let json = resp.jsonObject else {
                emitError("dino hitl: failed to get HITL status")
                throw CLIExitError(code: 1)
            }
            let isActive = json["isHitlActive"] as? Bool ?? false
            let challengeType = json["challengeType"] as? String ?? "none"
            let resolved = json["resolved"] as? Bool ?? true
            if isActive {
                emitOutput("HITL Guard: Security challenge ACTIVE [\(challengeType)]. Human completion required.")
            } else {
                emitOutput("HITL Guard: Normal (no challenge active, resolved=\(resolved)).")
            }
            return

        case "resolve":
            var bodyObj: [String: Any] = [:]
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                bodyObj["tabId"] = tid
            }
            let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let resp = try request(method: "POST", path: "/hitl/resolve", body: bodyData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "hitl resolve")
            emitOutput("HITL challenge resolved. Automation unblocked.")
            return

        default:
            emitError("dino hitl: unknown subcommand '\(sub)'. Expected 'status' or 'resolve'.")
            throw CLIExitError(code: 1)
        }
    }

    static func handleRoute(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard let sub = args.positionals.first?.lowercased() else {
            emitError("dino route: subcommand required (block, mock, list, clear)")
            throw CLIExitError(code: 1)
        }

        switch sub {
        case "block", "abort":
            guard args.positionals.count > 1 else {
                emitError("dino route block: pattern required (e.g. 'dino route block *://*.doubleclick.net/**')")
                throw CLIExitError(code: 1)
            }
            let pattern = args.positionals[1]
            var bodyObj: [String: Any] = ["pattern": pattern, "action": "abort"]
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                bodyObj["tabId"] = tid
            }
            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino route block: serialization failed")
                throw CLIExitError(code: 1)
            }
            let resp = try request(method: "POST", path: "/route", body: bodyData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "route block")
            emitOutput("Blocked network pattern: \(pattern)")
            return

        case "mock":
            guard args.positionals.count > 1 else {
                emitError("dino route mock: pattern required (e.g. 'dino route mock */api/user')")
                throw CLIExitError(code: 1)
            }
            let pattern = args.positionals[1]
            var bodyObj: [String: Any] = [
                "pattern": pattern,
                "action": "mock",
                "status": Int(args.stringOption(["--status"]) ?? "200") ?? 200
            ]
            if let customBody = args.stringOption(["--body"]) {
                if let data = customBody.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) {
                    bodyObj["body"] = json
                } else {
                    bodyObj["body"] = customBody
                }
            } else if args.positionals.count > 2 {
                let rest = args.positionals.dropFirst(2).joined(separator: " ")
                if let data = rest.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) {
                    bodyObj["body"] = json
                } else {
                    bodyObj["body"] = rest
                }
            }
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                bodyObj["tabId"] = tid
            }
            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino route mock: serialization failed")
                throw CLIExitError(code: 1)
            }
            let resp = try request(method: "POST", path: "/route", body: bodyData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "route mock")
            emitOutput("Mocked network pattern: \(pattern)")
            return

        case "list":
            var query = ""
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                query = "?tabId=\(encodeQueryComponent(tid))"
            }
            let resp = try request(method: "GET", path: "/route\(query)", socketPath: socketPath, port: port)
            guard resp.statusCode == 200, let json = resp.jsonObject else {
                emitError("dino route list: failed to fetch routes")
                throw CLIExitError(code: 1)
            }
            var hasRules = false
            if let blocked = json["blockedPatterns"] as? [String], !blocked.isEmpty {
                hasRules = true
                emitOutput("Blocked Patterns (\(blocked.count)):")
                for p in blocked {
                    emitOutput("  - [BLOCK] \(p)")
                }
            }
            if let routes = json["routes"] as? [[String: Any]], !routes.isEmpty {
                hasRules = true
                emitOutput("Active Routes (\(routes.count)):")
                for r in routes {
                    let u = (r["url"] as? String) ?? "*"
                    let isBlock = r["block"] as? Bool ?? false
                    let status = (r["status"] as? Int) ?? 200
                    if isBlock {
                        emitOutput("  - [BLOCK] \(u)")
                    } else {
                        emitOutput("  - [MOCK \(status)] \(u)")
                    }
                }
            }
            if !hasRules {
                emitOutput("No active network routes configured.")
            }
            return

        case "clear":
            var query = ""
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                query = "?tabId=\(encodeQueryComponent(tid))"
            }
            let resp = try request(method: "DELETE", path: "/route\(query)", socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "route clear")
            emitOutput("All network routes cleared.")
            return

        default:
            emitError("dino route: unknown subcommand '\(sub)'. Expected block, mock, list, or clear.")
            throw CLIExitError(code: 1)
        }
    }
}
