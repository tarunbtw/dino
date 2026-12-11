//
//  DinoCLIHandlers+Nav.swift
//  dino
//

import Foundation
import Darwin

extension DinoCLIClient {
    static func handleOpen(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard let rawURL = args.positionals.first, !rawURL.isEmpty else {
            emitError("dino open: URL argument is required (e.g. 'dino open https://example.com')")
            throw CLIExitError(code: 1)
        }

        var url = rawURL
        if !url.contains("://") && !url.hasPrefix("about:") && !url.hasPrefix("file:") {
            let parsed = URLParser.parse(rawURL)
            url = parsed.absoluteString
        }

        var bodyObj: [String: Any] = ["url": url]
        if args.boolFlag(["--allow-local-files", "--local", "-l"]) || url.hasPrefix("file://") {
            bodyObj["allowLocalFiles"] = true
        }
        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        if let tid = resolvedTid {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino open: failed to serialize request payload")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/navigate", body: bodyData, timeoutSeconds: 30, socketPath: socketPath, port: port, allowAutoSpawn: true)
        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            let code = (resp.jsonObject?["code"] as? String) ?? "NAVIGATION_FAILED"
            emitError("dino open: [\(code)] \(errMsg)")
            throw CLIExitError(code: 1)
        }

        guard let json = resp.jsonObject else {
            emitOutput("Loaded: \(url)")
            return
        }

        if let success = json["success"] as? Bool, !success {
            let errMsg = (json["error"] as? String) ?? (json["message"] as? String) ?? "Navigation failed"
            let code = (json["code"] as? String) ?? "NAVIGATION_FAILED"
            emitError("dino open: [\(code)] \(errMsg)")
            throw CLIExitError(code: 1)
        }

        // Re-resolve endpoint in case allowAutoSpawn just booted a new worker
        let followUp = resolveFollowUpEndpoint(port: port, socketPath: socketPath)

        // Compound --wait support for open (e.g. dino open https://example.com --wait auto)
        let waitMode = args.stringOption(["--wait", "-w"]) ?? (args.boolFlag(["--wait", "-w"]) ? "auto" : nil)
        if let waitArg = waitMode {
            var waitBody: [String: Any] = ["mode": waitArg]
            if let tid = resolvedTid { waitBody["tabId"] = tid }
            if let wData = try? JSONSerialization.data(withJSONObject: waitBody) {
                let waitResp = try request(method: "POST", path: "/wait", body: wData, timeoutSeconds: 15, socketPath: followUp.socketPath, port: followUp.port)
                _ = try validateActionResponse(waitResp, command: "wait")
            }
        }

        let shouldSnap = args.boolFlag(["--snap", "-s"])
        if shouldSnap {
            var snapArgs = args
            if !snapArgs.boolFlag(["--all"]) {
                snapArgs.flags.insert("--viewport")
            }
            try handleSnap(args: snapArgs, port: followUp.port, socketPath: followUp.socketPath)
            return
        }

        let finalURL = (json["navigatedTo"] as? String) ?? (json["url"] as? String) ?? url
        if let title = json["title"] as? String, !title.isEmpty {
            emitOutput("Loaded: \(finalURL) - \"\(title)\"")
        } else {
            emitOutput("Loaded: \(finalURL)")
        }
        return
    }

    static func handleNavAction(_ action: String, args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var bodyObj: [String: Any] = ["action": action]
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino \(action): failed to serialize request payload")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/navigate", body: bodyData, timeoutSeconds: 15, socketPath: socketPath, port: port)
        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            let code = (resp.jsonObject?["code"] as? String) ?? "ACTION_FAILED"
            emitError("dino \(action): [\(code)] \(errMsg)")
            throw CLIExitError(code: 1)
        }

        if let json = resp.jsonObject, let success = json["success"] as? Bool, !success {
            let errMsg = (json["error"] as? String) ?? (json["message"] as? String) ?? "Action failed"
            let code = (json["code"] as? String) ?? "ACTION_FAILED"
            emitError("dino \(action): [\(code)] \(errMsg)")
            throw CLIExitError(code: 1)
        }

        // Compound --wait support (e.g. dino back --wait auto or dino reload -w)
        let waitMode = args.stringOption(["--wait", "-w"]) ?? (args.boolFlag(["--wait", "-w"]) ? "auto" : nil)
        if let waitArg = waitMode {
            var waitBody: [String: Any] = ["mode": waitArg]
            if let tid = bodyObj["tabId"] as? String { waitBody["tabId"] = tid }
            if let wData = try? JSONSerialization.data(withJSONObject: waitBody) {
                let waitResp = try request(method: "POST", path: "/wait", body: wData, timeoutSeconds: 15, socketPath: socketPath, port: port)
                _ = try validateActionResponse(waitResp, command: "wait")
            }
        }

        switch action {
        case "back": emitOutput("Navigated back")
        case "forward": emitOutput("Navigated forward")
        case "reload": emitOutput("Reloaded page")
        default: emitOutput("Action completed: \(action)")
        }
        return
    }


    static func handleWait(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var timeoutMs = 5000
        var durationMs: Int? = nil
        var selector = args.stringOption(["--selector", "-s", "--target", "-t"]) ?? ""
        var urlPattern = args.stringOption(["--url"]) ?? ""
        let textPattern = args.stringOption(["--text"]) ?? ""
        let stateExpected = args.stringOption(["--state"]) ?? ""
        var mode = args.stringOption(["--mode", "-m"]) ?? "auto"

        for pos in args.positionals {
            if let num = Int(pos) {
                timeoutMs = num
                durationMs = num
            } else if pos.hasPrefix("http://") || pos.hasPrefix("https://") {
                urlPattern = pos
                if mode == "auto" { mode = "navigation" }
            } else if pos.hasPrefix("#") || pos.hasPrefix(".") || pos.hasPrefix("[") || selector.isEmpty {
                selector = pos
                if mode == "auto" && textPattern.isEmpty && stateExpected.isEmpty { mode = "selector" }
            }
        }
        if let dStr = args.stringOption(["--duration"]), let d = Int(dStr) {
            durationMs = d
            timeoutMs = max(timeoutMs, d)
            if mode == "auto" { mode = "timeout" }
        }
        if let tStr = args.stringOption(["--timeout"]), let t = Int(tStr) {
            timeoutMs = t
        }
        if !textPattern.isEmpty && (mode == "auto" || mode == "default") { mode = "text" }
        if !stateExpected.isEmpty && (mode == "auto" || mode == "default") { mode = "state" }

        var bodyObj: [String: Any] = [
            "mode": mode,
            "timeoutMs": timeoutMs,
            "selector": selector,
            "urlPattern": urlPattern
        ]
        if let d = durationMs { bodyObj["durationMs"] = d }
        if !textPattern.isEmpty { bodyObj["text"] = textPattern }
        if !stateExpected.isEmpty { bodyObj["state"] = stateExpected }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino wait: failed to encode wait payload")
            throw CLIExitError(code: 1)
        }

        let waitMs = max(timeoutMs, durationMs ?? 0)
        let sockTimeout = max(10, Int(Double(waitMs) / 1000.0) + 5)
        let resp = try request(method: "POST", path: "/wait", body: bodyData, timeoutSeconds: sockTimeout, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "wait")

        let desc: String
        if !textPattern.isEmpty { desc = "text '\(textPattern)'" }
        else if !stateExpected.isEmpty { desc = "state '\(stateExpected)' on \(selector)" }
        else { desc = mode }
        emitOutput("Wait completed (\(desc))")
        return
    }


    static func handleDialog(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let action = args.positionals.first?.lowercased()
        var bodyObj: [String: Any] = [:]

        if let act = action, ["accept", "dismiss", "wait"].contains(act) {
            bodyObj["policy"] = act
            if act != "wait" { bodyObj["action"] = act }
        }
        if let pol = args.stringOption(["--policy"]) {
            bodyObj["policy"] = pol
        }
        if let resp = args.stringOption(["--response"]) {
            bodyObj["response"] = resp
            bodyObj["promptResponse"] = resp
        }
        let isMutation = !bodyObj.isEmpty
        let resolvedTid = try args.stringOption(["--tab"]).flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        if isMutation, let tid = resolvedTid {
            bodyObj["tabId"] = tid
        }

        let path = (!isMutation && resolvedTid != nil) ? "/dialog?tabId=\(encodeQueryComponent(resolvedTid!))" : "/dialog"
        let bodyData = isMutation ? (try? JSONSerialization.data(withJSONObject: bodyObj)) : nil
        let method = isMutation ? "POST" : "GET"
        let resp = try request(method: method, path: path, body: bodyData, socketPath: socketPath, port: port)
        if resp.statusCode >= 200 && resp.statusCode < 300, let json = resp.jsonObject {
            let policy = json["policy"] as? String ?? "unknown"
            let hasPending = json["hasPendingDialog"] as? Bool ?? false
            let last = json["lastDialog"] as? String ?? "none"
            emitOutput("dialog policy: \(policy)  hasPending: \(hasPending)  lastDialog: \(last)")
            return
        } else {
            _ = try validateActionResponse(resp, command: "dialog")
            throw CLIExitError(code: 1)
        }
    }

}
