//
//  DinoCLIHandlers+Session.swift
//  dino
//

import Foundation
import Darwin

extension DinoCLIClient {
    static func handleExtensions(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased()
        if sub == "enable" || sub == "disable" || sub == "toggle" {
            guard args.positionals.count > 1 else {
                emitError("dino ext \(sub ?? ""): missing extension id")
                throw CLIExitError(code: 1)
            }
            let extId = args.positionals[1]
            var bodyObj: [String: Any] = ["id": extId]
            if sub == "enable" { bodyObj["enabled"] = true }
            if sub == "disable" { bodyObj["enabled"] = false }
            let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let resp = try request(method: "POST", path: "/extensions/toggle", body: bodyData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "ext toggle")
            if let json = resp.jsonObject, let enabled = json["enabled"] as? Bool {
                emitOutput("extension \(extId): \(enabled ? "enabled" : "disabled")")
            } else {
                emitOutput("extension \(extId): toggled")
            }
            return
        }

        let resp = try request(method: "GET", path: "/extensions", body: nil, socketPath: socketPath, port: port)
        if resp.statusCode >= 200 && resp.statusCode < 300,
           let json = resp.jsonObject,
           let exts = json["extensions"] as? [[String: Any]] {
            if exts.isEmpty {
                emitOutput("No extensions installed.")
            } else {
                for ext in exts {
                    let id = ext["id"] as? String ?? ""
                    let name = ext["name"] as? String ?? "Unnamed"
                    let ver = ext["version"] as? String ?? "0.0"
                    let en = (ext["enabled"] as? Bool ?? false) ? "enabled" : "disabled"
                    emitOutput("• \(name) (v\(ver)) [\(en)] id: \(id)")
                }
            }
            return
        } else {
            _ = try validateActionResponse(resp, command: "extensions")
            throw CLIExitError(code: 1)
        }
    }

    static func handleTabs(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased()

        if sub == "new" {
            var targetURL: String? = nil
            if args.positionals.count > 1 {
                let raw = args.positionals[1]
                if !raw.contains("://") && !raw.hasPrefix("about:") && !raw.hasPrefix("file:") {
                    targetURL = URLParser.parse(raw).absoluteString
                } else {
                    targetURL = raw
                }
            }

            var bodyObj: [String: Any] = [:]
            if let u = targetURL { bodyObj["url"] = u }

            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino tab new: serialization failed")
                throw CLIExitError(code: 1)
            }

            let resp = try request(method: "POST", path: "/tabs/new", body: bodyData, socketPath: socketPath, port: port, allowAutoSpawn: true)
            guard resp.statusCode == 200, let json = resp.jsonObject else {
                let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
                emitError("dino tab new: \(errMsg)")
                throw CLIExitError(code: 1)
            }

            let tabId = json["tabId"] as? String ?? ""
            let url = json["url"] as? String ?? ""

            // Compound --wait support (e.g. dino tab new https://example.com --wait)
            let followUp = resolveFollowUpEndpoint(port: port, socketPath: socketPath)
            try performCompoundWaitIfRequested(args: args, tabId: tabId, port: followUp.port, socketPath: followUp.socketPath)

            emitOutput("Created tab: \(tabId) (\(url.isEmpty ? "about:blank" : url))")
            return
        }

        if sub == "switch" || sub == "focus" {
            let verb = sub ?? "switch"
            guard args.positionals.count > 1 else {
                emitError("dino tab \(verb): tab ID or index required (e.g. 'dino tab \(verb) 1')")
                throw CLIExitError(code: 1)
            }
            let target = args.positionals[1]
            guard let resolvedId = try resolveTabId(target, port: port, socketPath: socketPath) else {
                emitError("dino tab \(verb): could not resolve tab '\(target)'")
                throw CLIExitError(code: 1)
            }

            let bodyObj = ["id": resolvedId]
            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino tab switch: serialization failed")
                throw CLIExitError(code: 1)
            }

            let resp = try request(method: "POST", path: "/tabs/switch", body: bodyData, socketPath: socketPath, port: port)
            guard resp.statusCode == 200 else {
                let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
                emitError("dino tab switch: \(errMsg)")
                throw CLIExitError(code: 1)
            }

            emitOutput("Switched to tab: \(resolvedId)")
            return
        }

        if sub == "close" {
            var target = args.positionals.count > 1 ? args.positionals[1] : nil
            if target == nil {
                // If not provided, find currently active tab
                let statusResp = try request(method: "GET", path: "/status", socketPath: socketPath, port: port)
                target = statusResp.jsonObject?["activeTabId"] as? String
            }
            guard let t = target, let resolvedId = try resolveTabId(t, port: port, socketPath: socketPath) else {
                emitError("dino tab close: no active tab to close")
                throw CLIExitError(code: 1)
            }

            let bodyObj = ["id": resolvedId]
            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino tab close: serialization failed")
                throw CLIExitError(code: 1)
            }

            let resp = try request(method: "POST", path: "/tabs/close", body: bodyData, socketPath: socketPath, port: port)
            guard resp.statusCode == 200 else {
                let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
                emitError("dino tab close: \(errMsg)")
                throw CLIExitError(code: 1)
            }

            emitOutput("Closed tab: \(resolvedId)")
            return
        }

        if sub == "tier" {
            guard args.positionals.count >= 3 else {
                emitError("dino tab tier: target and tier required (e.g. 'dino tab tier 1 cold')")
                throw CLIExitError(code: 1)
            }
            let target = args.positionals[1]
            let tierVal = args.positionals[2].lowercased()
            guard ["hot", "warm", "cold"].contains(tierVal) else {
                emitError("dino tab tier: invalid tier '\(args.positionals[2])' (expected hot, warm, or cold)")
                throw CLIExitError(code: 1)
            }
            guard let resolvedId = try resolveTabId(target, port: port, socketPath: socketPath) else {
                emitError("dino tab tier: tab not found '\(target)'")
                throw CLIExitError(code: 1)
            }
            let bodyData = try? JSONSerialization.data(withJSONObject: ["tabId": resolvedId, "tier": tierVal])
            let resp = try request(method: "POST", path: "/tabs/tier", body: bodyData, socketPath: socketPath, port: port)
            let json = try validateActionResponse(resp, command: "tab tier")
            let appliedTier = (json["tier"] as? String) ?? tierVal
            emitOutput("Tab \(resolvedId) tier -> \(appliedTier)")
            return
        }

        if let unknownSub = sub, !unknownSub.isEmpty, unknownSub != "list" {
            emitError("dino tab: unknown subcommand '\(unknownSub)'. Expected list, new, focus, switch, tier, or close.")
            throw CLIExitError(code: 1)
        }

        // Default: list all tabs in clean tabular form (or JSON with -j/--json)
        let resp = try request(method: "GET", path: "/tabs", socketPath: socketPath, port: port)
        guard resp.statusCode == 200, let json = resp.jsonObject, let tabs = json["tabs"] as? [[String: Any]] else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino tabs: \(errMsg)")
            throw CLIExitError(code: 1)
        }
        if args.boolFlag(["--json", "-j"]) {
            emitOutput(resp.bodyString)
            return
        }

        if tabs.isEmpty {
            emitOutput("No open tabs")
            return
        }

        let lines = tabs.enumerated().map { idx, tab -> String in
            let isActive = (tab["active"] as? Bool) ?? (tab["isActive"] as? Bool) ?? false
            let marker = isActive ? "*" : " "
            let id = tab["id"] as? String ?? ""
            let url = DinoDOMSanitizer.stripBreakoutTokens(tab["url"] as? String ?? "")
            let title = DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: tab["title"] as? String ?? ""))
            let titleSuffix = title.isEmpty ? "" : " - \"\(title)\""
            return "\(marker) [\(idx + 1)] \(id)  \(url)\(titleSuffix)"
        }
        emitOutput(DinoDOMSanitizer.wrapUntrusted(lines.joined(separator: "\n"), source: "tabs"))
        return
    }

    static func handleWindows(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased()
        let isJson = args.boolFlag(["--json", "-j"])

        func resolveWindowId(_ raw: String) throws -> String {
            if UUID(uuidString: raw) != nil { return raw }
            let listResp = try request(method: "GET", path: "/windows", socketPath: socketPath, port: port)
            let windows = (listResp.jsonObject?["windows"] as? [[String: Any]]) ?? []
            if let idx = Int(raw), idx >= 1, idx <= windows.count, let wid = windows[idx - 1]["windowId"] as? String {
                return wid
            }
            if let match = windows.first(where: { ($0["windowId"] as? String)?.lowercased().hasPrefix(raw.lowercased()) == true }),
               let wid = match["windowId"] as? String {
                return wid
            }
            return raw
        }

        if sub == "new" {
            let resp = try request(method: "POST", path: "/windows/new", body: Data("{}".utf8), socketPath: socketPath, port: port)
            let json = try validateActionResponse(resp, command: "window new")
            emitOutput("Created window: \(json["windowId"] as? String ?? "")")
            return
        }

        if sub == "focus" || sub == "switch" {
            guard args.positionals.count > 1 else {
                emitError("dino window \(sub ?? "focus"): window ID or index required (e.g. 'dino window focus 1')")
                throw CLIExitError(code: 1)
            }
            let wid = try resolveWindowId(args.positionals[1])
            let bData = try? JSONSerialization.data(withJSONObject: ["windowId": wid])
            let resp = try request(method: "POST", path: "/windows/focus", body: bData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "window focus")
            emitOutput("Focused window: \(wid)")
            return
        }

        if sub == "close" {
            let bData: Data?
            if args.positionals.count > 1 {
                let wid = try resolveWindowId(args.positionals[1])
                bData = try? JSONSerialization.data(withJSONObject: ["windowId": wid])
            } else {
                bData = Data("{}".utf8)
            }
            let resp = try request(method: "POST", path: "/windows/close", body: bData, socketPath: socketPath, port: port)
            let json = try validateActionResponse(resp, command: "window close")
            emitOutput("Closed window: \(json["closedWindowId"] as? String ?? "")")
            return
        }

        if let unknownSub = sub, !unknownSub.isEmpty, unknownSub != "list" {
            emitError("dino window: unknown subcommand '\(unknownSub)'. Expected list, new, focus, or close.")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "GET", path: "/windows", socketPath: socketPath, port: port)
        let json = try validateActionResponse(resp, command: "windows")
        if isJson {
            emitOutput(resp.bodyString)
            return
        }
        guard let windows = json["windows"] as? [[String: Any]], !windows.isEmpty else {
            emitOutput("No open windows")
            return
        }
        for (idx, w) in windows.enumerated() {
            let marker = (w["active"] as? Bool) == true ? "*" : " "
            let wid = w["windowId"] as? String ?? ""
            let tabCount = w["tabCount"] as? Int ?? 0
            let url = w["activeURL"] as? String ?? ""
            emitOutput("\(marker) [\(idx + 1)] \(wid)  (\(tabCount) tab(s))  \(url)")
        }
    }


    static func handleSession(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard let subcmd = args.positionals.first?.lowercased() else {
            emitError("dino session: Missing subcommand. Usage: dino session save [name|path] | dino session restore <name|path>")
            throw CLIExitError(code: 1)
        }

        let isJson = args.boolFlag(["--json", "-j"])
        var tabQuery = ""
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            tabQuery = "?tabId=\(tid)"
        }

        let home = DinoVersion.homeDirectoryPath
        let sessionsDir = "\(home)/.dino/sessions"
        try? FileManager.default.createDirectory(atPath: sessionsDir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: 0o700
        ])

        func resolveSessionPath(_ target: String?) -> String {
            guard let t = target, !t.isEmpty else {
                return "\(sessionsDir)/default.json"
            }
            if t.contains("/") || t.hasSuffix(".json") {
                return DinoVersion.expandingTilde(in: t)
            }
            return "\(sessionsDir)/\(t).json"
        }

        switch subcmd {
        case "save", "export":
            let targetArg = args.positionals.count > 1 ? args.positionals[1] : nil
            let filePath = resolveSessionPath(targetArg)
            let resp = try request(method: "GET", path: "/session/export\(tabQuery)", timeoutSeconds: 30, socketPath: socketPath, port: port)
            guard resp.statusCode == 200 else {
                let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
                emitError("dino session save: \(errMsg)")
                throw CLIExitError(code: 1)
            }
            do {
                let fileURL = URL(fileURLWithPath: filePath)
                let parent = fileURL.deletingLastPathComponent().path
                try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try resp.body.write(to: fileURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: filePath)
                if isJson {
                    emitOutput(resp.bodyString)
                } else {
                    let cookiesCount = (resp.jsonObject?["cookies"] as? [Any])?.count ?? 0
                    let originsCount = (resp.jsonObject?["origins"] as? [Any])?.count ?? 0
                    emitOutput("✅ Saved session state (\(cookiesCount) cookies, \(originsCount) origins) to \(filePath)")
                }
                return
            } catch {
                emitError("dino session save: Failed to write session file: \(error.localizedDescription)")
                throw CLIExitError(code: 1)
            }

        case "restore", "import", "load":
            guard args.positionals.count > 1 else {
                emitError("dino session restore: Missing session name or file path. Usage: dino session restore <name|path>")
                throw CLIExitError(code: 1)
            }
            let filePath = resolveSessionPath(args.positionals[1])
            guard FileManager.default.fileExists(atPath: filePath),
                  let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)) else {
                emitError("dino session restore: Session file not found at \(filePath)")
                throw CLIExitError(code: 1)
            }
            let resp = try request(method: "POST", path: "/session/import\(tabQuery)", body: data, timeoutSeconds: 30, socketPath: socketPath, port: port)
            guard resp.statusCode == 200 else {
                let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
                emitError("dino session restore: \(errMsg)")
                throw CLIExitError(code: 1)
            }
            if isJson {
                emitOutput(resp.bodyString)
            } else {
                let cCount = resp.jsonObject?["cookiesImported"] as? Int ?? 0
                let oCount = resp.jsonObject?["originsImported"] as? Int ?? 0
                emitOutput("✅ Restored session state (\(cCount) cookies, \(oCount) origins) from \(filePath)")
            }
            return

        default:
            emitError("dino session: Unknown subcommand '\(subcmd)'. Usage: dino session save [name|path] | dino session restore <name|path>")
            throw CLIExitError(code: 1)
        }
    }


    static func handleStorage(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased() ?? "get"
        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        var queryParts: [String] = []
        if let tid = resolvedTid { queryParts.append("tabId=\(encodeQueryComponent(tid))") }
        if args.boolFlag(["--raw"]) { queryParts.append("raw=true") }
        if let t = args.stringOption(["--type"]) { queryParts.append("type=\(encodeQueryComponent(t))") }
        let qStr = queryParts.isEmpty ? "" : "?" + queryParts.joined(separator: "&")

        switch sub {
        case "get":
            let resp = try request(method: "GET", path: "/storage\(qStr)", socketPath: socketPath, port: port)
            let json = try validateActionResponse(resp, command: "storage get")
            if let data = try? JSONSerialization.data(withJSONObject: json, options: .prettyPrinted),
               let str = String(data: data, encoding: .utf8) {
                emitOutput(str)
            }
            return

        case "clear":
            var bodyObj: [String: Any] = [:]
            if let tid = resolvedTid { bodyObj["tabId"] = tid }
            if let t = args.stringOption(["--type"]) { bodyObj["type"] = t }
            let bData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let resp = try request(method: "DELETE", path: "/storage\(qStr)", body: bData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "storage clear")
            emitOutput("Storage cleared")
            return

        case "set":
            guard args.positionals.count >= 3 else {
                emitError("dino storage set: requires key and value (e.g. 'dino storage set auth_token abc')")
                throw CLIExitError(code: 1)
            }
            let key = args.positionals[1]
            let val = args.positionals[2]
            let isSession = args.boolFlag(["--session"])
            var bodyObj: [String: Any] = [:]
            if let tid = resolvedTid { bodyObj["tabId"] = tid }
            if isSession {
                bodyObj["sessionStorage"] = [key: val]
            } else {
                bodyObj["localStorage"] = [key: val]
            }
            let bData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let resp = try request(method: "POST", path: "/storage", body: bData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "storage set")
            emitOutput("Set \(isSession ? "sessionStorage" : "localStorage") '\(key)' = '\(val)'")
            return

        default:
            emitError("Unknown storage subcommand '\(sub)'. Expected 'get', 'set', or 'clear'.")
            throw CLIExitError(code: 1)
        }
    }

    static func handleCookies(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let sub = args.positionals.first?.lowercased() ?? "get"
        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        var queryParts: [String] = []
        if let tid = resolvedTid { queryParts.append("tabId=\(encodeQueryComponent(tid))") }
        if let d = args.stringOption(["--domain", "-d"]) { queryParts.append("domain=\(encodeQueryComponent(d))") }
        if args.boolFlag(["--all-domains", "--all", "-a"]) { queryParts.append("allDomains=true") }
        if args.boolFlag(["--raw"]) { queryParts.append("raw=true") }
        let qStr = queryParts.isEmpty ? "" : "?" + queryParts.joined(separator: "&")

        switch sub {
        case "set":
            let nonSubPositionals = args.positionals.dropFirst()
            guard nonSubPositionals.count >= 2 else {
                emitError("dino cookies set: requires name and value (e.g. 'dino cookies set session_id abc123 --domain example.com')")
                throw CLIExitError(code: 1)
            }
            let name = Array(nonSubPositionals)[0]
            let val = Array(nonSubPositionals)[1]
            var cookieObj: [String: Any] = ["name": name, "value": val]
            if let d = args.stringOption(["--domain", "-d"]) { cookieObj["domain"] = d }
            if let p = args.stringOption(["--path"]) { cookieObj["path"] = p }
            if args.boolFlag(["--secure"]) { cookieObj["isSecure"] = true }
            var bodyObj: [String: Any] = ["cookies": [cookieObj]]
            if let tid = resolvedTid { bodyObj["tabId"] = tid }
            let bData = try? JSONSerialization.data(withJSONObject: bodyObj)
            let resp = try request(method: "POST", path: "/cookies", body: bData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "cookies set")
            emitOutput("Set cookie '\(name)'")
            return

        case "clear", "del", "delete":
            let resp = try request(method: "DELETE", path: "/cookies\(qStr)", socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "cookies clear")
            emitOutput("Cookies cleared")
            return

        default:
            let resp = try request(method: "GET", path: "/cookies\(qStr)", socketPath: socketPath, port: port)
            let json = try validateActionResponse(resp, command: sub == "get" || sub == "list" ? "cookies get" : "cookies")
            if args.boolFlag(["--json", "-j"]) {
                if let data = try? JSONSerialization.data(withJSONObject: json, options: .prettyPrinted),
                   let str = String(data: data, encoding: .utf8) {
                    emitOutput(str)
                } else {
                    emitOutput(resp.bodyString)
                }
                return
            }
            guard let cookies = json["cookies"] as? [[String: Any]], !cookies.isEmpty else {
                emitOutput("No cookies found")
                return
            }
            for c in cookies {
                let name = c["name"] as? String ?? ""
                let val = c["value"] as? String ?? ""
                let domain = c["domain"] as? String ?? ""
                let path = c["path"] as? String ?? "/"
                let secure = (c["isSecure"] as? Bool) == true ? " [secure]" : ""
                let httpOnly = (c["isHTTPOnly"] as? Bool) == true ? " [httpOnly]" : ""
                emitOutput("\(domain)\(path) : \(name)=\(val)\(secure)\(httpOnly)")
            }
            return
        }
    }


    static func handlePlaybook(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard let sub = args.positionals.first?.lowercased() else {
            emitError("dino playbook: subcommand required (record, stop, run, replay, list, export, delete)")
            throw CLIExitError(code: 1)
        }

        switch sub {
        case "record":
            var name = "playbook"
            if args.positionals.count > 1 {
                name = args.positionals[1]
            } else if let n = args.stringOption(["--name"]) {
                name = n
            }
            var bodyObj: [String: Any] = ["name": name]
            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                bodyObj["tabId"] = tid
            }
            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino playbook record: failed to encode request")
                throw CLIExitError(code: 1)
            }
            let resp = try request(method: "POST", path: "/playbook/record", body: bodyData, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "playbook record")
            emitOutput("Started recording playbook '\(name)'")
            return

        case "stop":
            let resp = try request(method: "POST", path: "/playbook/stop", socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "playbook stop")
            if let json = resp.jsonObject,
               let name = json["name"] as? String,
               let count = json["actionCount"] as? Int {
                emitOutput("Stopped recording. Saved playbook '\(name)' with \(count) action(s).")
            } else {
                emitOutput("Playbook recording stopped.")
            }
            return

        case "run", "replay":
            guard args.positionals.count > 1 || args.stringOption(["--name"]) != nil else {
                emitError("dino playbook run: playbook name required (e.g. 'dino playbook run checkout')")
                throw CLIExitError(code: 1)
            }
            let name = args.positionals.count > 1 ? args.positionals[1] : args.stringOption(["--name"])!
            var bodyObj: [String: Any] = ["name": name]

            var variables: [String: String] = [:]
            let varList = (args.multiOptions["--var"] ?? []) + (args.multiOptions["-V"] ?? []) + (args.multiOptions["--param"] ?? [])
            if !varList.isEmpty {
                for item in varList {
                    if let eq = item.firstIndex(of: "=") {
                        let k = String(item[..<eq]).trimmingCharacters(in: .whitespaces)
                        let v = String(item[item.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                        variables[k] = v
                    }
                }
            } else if let single = args.stringOption(["--var", "-V", "--param"]) {
                if let eq = single.firstIndex(of: "=") {
                    let k = String(single[..<eq]).trimmingCharacters(in: .whitespaces)
                    let v = String(single[single.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    variables[k] = v
                }
            }
            if !variables.isEmpty {
                bodyObj["variables"] = variables
            }

            if let tabArg = args.stringOption(["--tab"]),
               let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
                bodyObj["tabId"] = tid
            }
            guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                emitError("dino playbook run: failed to encode request")
                throw CLIExitError(code: 1)
            }
            let resp = try request(method: "POST", path: "/playbook/replay", body: bodyData, timeoutSeconds: 60, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "playbook run")
            if let json = resp.jsonObject,
               let total = json["total"] as? Int,
               let executed = json["executed"] as? Int {
                emitOutput("Replayed '\(name)': \(executed)/\(total) step(s) executed successfully (0 tokens).")
            } else {
                emitOutput("Playbook '\(name)' replayed successfully.")
            }
            return

        case "list":
            let resp = try request(method: "GET", path: "/playbook/list", socketPath: socketPath, port: port)
            guard resp.statusCode == 200, let json = resp.jsonObject else {
                emitError("dino playbook list: failed to fetch playbooks")
                throw CLIExitError(code: 1)
            }
            let playbooks = json["playbooks"] as? [String] ?? []
            if playbooks.isEmpty {
                emitOutput("No saved playbooks found in ~/.dino/playbooks/")
            } else {
                emitOutput("Saved Playbooks (\(playbooks.count)):")
                for pb in playbooks {
                    emitOutput("  - \(pb)")
                }
            }
            return

        case "export":
            guard args.positionals.count > 1 || args.stringOption(["--name"]) != nil else {
                emitError("dino playbook export: playbook name required (e.g. 'dino playbook export checkout')")
                throw CLIExitError(code: 1)
            }
            let name = args.positionals.count > 1 ? args.positionals[1] : args.stringOption(["--name"])!
            let path = "/playbook/export?name=\(URLParser.encodeQueryComponent(name))"
            let resp = try request(method: "GET", path: path, socketPath: socketPath, port: port)
            guard resp.statusCode == 200 else {
                _ = try validateActionResponse(resp, command: "playbook export")
                throw CLIExitError(code: 1)
            }
            emitOutput(resp.bodyString)
            return

        case "delete", "rm":
            guard args.positionals.count > 1 || args.stringOption(["--name"]) != nil else {
                emitError("dino playbook delete: playbook name required (e.g. 'dino playbook delete checkout')")
                throw CLIExitError(code: 1)
            }
            let name = args.positionals.count > 1 ? args.positionals[1] : args.stringOption(["--name"])!
            let path = "/playbook?name=\(URLParser.encodeQueryComponent(name))"
            let resp = try request(method: "DELETE", path: path, socketPath: socketPath, port: port)
            _ = try validateActionResponse(resp, command: "playbook delete")
            emitOutput("Deleted playbook '\(name)'")
            return

        default:
            emitError("dino playbook: unknown subcommand '\(sub)'. Expected record, stop, run, list, export, or delete.")
            throw CLIExitError(code: 1)
        }
    }

}
