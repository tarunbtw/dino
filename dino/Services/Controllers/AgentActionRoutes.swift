//
//  AgentActionRoutes.swift
//  dino
//
//  Created by tarun on 12/10/26.
//

import Foundation
import Network
import WebKit

extension DinoAgentServer {
    private func checkActionPolicy(tab: Tab, actionName: String, targetName: String, connection: DinoConnection, origin: String?) -> Bool {
        guard policyMode != "permissive", let host = tab.url?.host, !host.isEmpty else {
            return true
        }
        if policyMode == "strict", !isDomainAllowed(host) {
            recordSecurityAudit(type: "action_blocked", message: "\(actionName) on unlisted domain '\(host)' blocked by strict policy", origin: host, isBlocked: true)
            sendError(connection: connection, status: "403 Forbidden", code: "DOMAIN_NOT_ALLOWED", message: "Action blocked: domain '\(host)' is not allowlisted under strict policy.", origin: origin)
            return false
        }
        if policyMode == "ask", !isDomainAllowed(host) {
            let item = PendingApprovalItem(id: UUID().uuidString, type: actionName, target: "\(host): \(targetName)", timestamp: Date().timeIntervalSince1970 * 1000.0)
            pendingApprovals.append(item)
            if pendingApprovals.count > 100 { pendingApprovals.removeFirst() }
            recordSecurityAudit(type: "approval_requested", message: "Approval requested (\(item.id)) for \(actionName) on \(host)", origin: host, isBlocked: true)
            sendJSON(connection: connection, status: "409 Conflict", object: [
                "success": false,
                "code": "APPROVAL_REQUIRED",
                "error": "Domain '\(host)' requires approval under ask policy.",
                "approvalId": item.id
            ], origin: origin)
            return false
        }
        return true
    }

    func handleActionRoute(method: String, cleanPath: String, bodyData: Data?, queryItem: ((String) -> String?)? = nil, connection: DinoConnection, origin: String?) async -> Bool {
        switch (method, cleanPath) {
        case ("POST", "/action"):
            guard let bodyData = bodyData, !bodyData.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_BODY", message: "Missing action body", origin: origin)
                return true
            }
            guard let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] else {
                sendError(connection: connection, status: "400 Bad Request", code: "MALFORMED_JSON", message: "Malformed JSON in action body", origin: origin)
                return true
            }
            let tid = extractTabId(queryItem: { queryItem?($0) }, bodyJSON: json)
            guard let activeTab = requireTab(id: tid, connection: connection, origin: origin) else { return true }
            let actionName = (json["action"] as? String) ?? cleanPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetName = (json["target"] as? String) ?? (json["selector"] as? String) ?? (activeTab.url?.host ?? "")
            guard checkActionPolicy(tab: activeTab, actionName: actionName, targetName: targetName, connection: connection, origin: origin) else {
                return true
            }
            do {
                let action = try JSONDecoder().decode(DinoAction.self, from: bodyData)
                let result = try await activeTab.performAction(action)
                let resData = try JSONEncoder().encode(result)
                let status: String
                if result.success {
                    var recordedAction = action
                    if (recordedAction.selector == nil || recordedAction.selector?.isEmpty == true),
                       let sel = result.selector, !sel.isEmpty {
                        recordedAction.selector = sel
                    }
                    AgentPlaybookManager.shared.record(action: recordedAction)
                    status = "200 OK"
                } else {
                    switch result.code {
                    case "STALE_REF", "SELECTOR_NOT_FOUND", "ELEMENT_NOT_FOUND":
                        status = "404 Not Found"
                    case "PENDING_DIALOG":
                        status = "409 Conflict"
                    default:
                        status = "400 Bad Request"
                    }
                }
                sendRaw(connection: connection, status: status, contentType: "application/json; charset=utf-8", data: resData, origin: origin)
            } catch let decodingError as DecodingError {
                let msg: String
                switch decodingError {
                case .dataCorrupted(let ctx):
                    msg = ctx.debugDescription
                case .keyNotFound(let key, _):
                    msg = "Missing required key '\(key.stringValue)'"
                case .typeMismatch(_, let ctx):
                    msg = ctx.debugDescription
                case .valueNotFound(_, let ctx):
                    msg = ctx.debugDescription
                @unknown default:
                    msg = decodingError.localizedDescription
                }
                let code = msg.contains("dialog policy") ? "INVALID_POLICY" : "INVALID_ACTION_PAYLOAD"
                sendError(connection: connection, status: "400 Bad Request", code: code, message: msg, origin: origin)
            } catch {
                sendError(connection: connection, status: "400 Bad Request", code: "ACTION_ERROR", message: error.localizedDescription, origin: origin)
            }
            return true

        case ("POST", "/upload"):
            guard let bodyData = bodyData, !bodyData.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_BODY", message: "Missing upload body", origin: origin)
                return true
            }
            guard let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] else {
                sendError(connection: connection, status: "400 Bad Request", code: "MALFORMED_JSON", message: "Malformed JSON in upload body", origin: origin)
                return true
            }
            let targetId = (json["elementId"] as? String) ?? (json["target"] as? String) ?? (json["selector"] as? String)
            guard let targetId = targetId, !targetId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_TARGET", message: "Missing required 'elementId' or 'target' in upload body", origin: origin)
                return true
            }
            var paths: [String] = []
            if let arr = json["paths"] as? [String] {
                paths = arr
            } else if let arr = json["files"] as? [String] {
                paths = arr
            } else if let single = json["path"] as? String {
                paths = [single]
            } else if let single = json["file"] as? String {
                paths = [single]
            }
            guard !paths.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_PATHS", message: "Missing required 'paths' or 'files' array in upload body", origin: origin)
                return true
            }
            let tid = extractTabId(queryItem: { queryItem?($0) }, bodyJSON: json)
            guard let activeTab = requireTab(id: tid, connection: connection, origin: origin) else { return true }
            let actionName = (json["action"] as? String) ?? cleanPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetName = (json["target"] as? String) ?? (json["selector"] as? String) ?? (activeTab.url?.host ?? "")
            guard checkActionPolicy(tab: activeTab, actionName: actionName, targetName: targetName, connection: connection, origin: origin) else {
                return true
            }
            do {
                let action = DinoAction(action: "upload", target: targetId, paths: paths)
                let result = try await activeTab.performAction(action)
                if result.success {
                    var recordedAction = action
                    if (recordedAction.selector == nil || recordedAction.selector?.isEmpty == true),
                       let sel = result.selector, !sel.isEmpty {
                        recordedAction.selector = sel
                    }
                    AgentPlaybookManager.shared.record(action: recordedAction)
                }
                let resData = try JSONEncoder().encode(result)
                let status: String = result.success ? "200 OK" : ((result.code == "STALE_REF" || result.code == "SELECTOR_NOT_FOUND" || result.code == "ELEMENT_NOT_FOUND") ? "404 Not Found" : "400 Bad Request")
                sendRaw(connection: connection, status: status, contentType: "application/json; charset=utf-8", data: resData, origin: origin)
            } catch {
                sendError(connection: connection, status: "400 Bad Request", code: "UPLOAD_ERROR", message: error.localizedDescription, origin: origin)
            }
            return true

        case ("POST", "/evaluate"), ("POST", "/eval"):
            guard let bodyData = bodyData, !bodyData.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_BODY", message: "Missing body in /evaluate", origin: origin)
                return true
            }
            guard let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] else {
                sendError(connection: connection, status: "400 Bad Request", code: "MALFORMED_JSON", message: "Malformed JSON in evaluate body", origin: origin)
                return true
            }
            guard let script = (json["script"] as? String) ?? (json["expression"] as? String) ?? (json["code"] as? String) else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_SCRIPT", message: "Missing script or expression string in body", origin: origin)
                return true
            }
            if script.utf8.count > 1_048_576 {
                sendError(
                    connection: connection,
                    status: "413 Payload Too Large",
                    code: "PAYLOAD_TOO_LARGE",
                    message: "Evaluate script exceeds 1 MB limit (\(script.utf8.count) bytes).",
                    origin: origin
                )
                return true
            }
            let tid = extractTabId(queryItem: { queryItem?($0) }, bodyJSON: json)
            guard let activeTab = requireTab(id: tid, connection: connection, origin: origin) else { return true }
            let actionName = (json["action"] as? String) ?? cleanPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let targetName = (json["target"] as? String) ?? (json["selector"] as? String) ?? (activeTab.url?.host ?? "")
            guard checkActionPolicy(tab: activeTab, actionName: actionName, targetName: targetName, connection: connection, origin: origin) else {
                return true
            }
            if activeTab.webView.isLoading {
                let start = Date()
                while activeTab.webView.isLoading && Date().timeIntervalSince(start) < 0.4 {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                }
                if activeTab.webView.isLoading {
                    sendError(
                        connection: connection,
                        status: "409 Conflict",
                        code: "NAVIGATION_BUSY",
                        message: "Cannot evaluate script: active page is currently navigating. Wait for navigation to complete before evaluating scripts.",
                        origin: origin
                    )
                    return true
                }
            }
            if let pending = activeTab.pendingDialog {
                sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                return true
            }
            let worldParam = (json["world"] as? String)?.lowercased() ?? "isolated"
            let contentWorld: WKContentWorld = (worldParam == "page") ? .page : .defaultClient

            let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
            let scriptToRun = DinoAgentServer.prepareEvalScript(trimmed)

            enum EvalRaceResult: @unchecked Sendable {
                case evaluated(Any?)
                case dialogAppeared(Tab.PendingDialog)
            }

            do {
                let raceResult: EvalRaceResult = try await withCheckedThrowingContinuation { continuation in
                    let guardOnce = ResumeOnce(continuation)

                    activeTab.onDialogAppeared = { pending in
                        if guardOnce.resume(returning: .dialogAppeared(pending)) {
                            activeTab.onDialogAppeared = nil
                        }
                    }

                    activeTab.webView.callAsyncJavaScript(scriptToRun, arguments: [:], in: nil, in: contentWorld) { result in
                        switch result {
                        case .success(let val):
                            activeTab.onDialogAppeared = nil
                            guardOnce.resume(returning: .evaluated(val))
                        case .failure(let error):
                            let nsErr = error as NSError
                            let isSyntax = (nsErr.userInfo["WKJavaScriptExceptionMessage"] as? String ?? "").contains("SyntaxError")
                            if isSyntax && scriptToRun != trimmed {
                                guard !guardOnce.isSettled else { return }
                                activeTab.webView.callAsyncJavaScript(trimmed, arguments: [:], in: nil, in: contentWorld) { retryResult in
                                    activeTab.onDialogAppeared = nil
                                    switch retryResult {
                                    case .success(let rVal):
                                        guardOnce.resume(returning: .evaluated(rVal))
                                    case .failure(let rErr):
                                        guardOnce.resume(throwing: rErr)
                                    }
                                }
                                return
                            }
                            activeTab.onDialogAppeared = nil
                            guardOnce.resume(throwing: error)
                        }
                    }
                }

                let evalResult: Any?
                switch raceResult {
                case .dialogAppeared(let pending):
                    sendPendingDialogConflict(pending: pending, activeTab: activeTab, connection: connection, origin: origin)
                    return true

                case .evaluated(let val):
                    evalResult = val
                }

                var responseObj: [String: Any] = ["success": true]
                if let val = evalResult {
                    if val is NSNull {
                        responseObj["result"] = NSNull()
                        responseObj["isNull"] = true
                    } else if let strVal = val as? String {
                        if strVal.count > 50_000 {
                            responseObj["result"] = String(strVal.prefix(50_000)) + "\n... [truncated by Dino: result exceeded 50,000 chars]"
                        } else {
                            responseObj["result"] = strVal
                        }
                    } else if JSONSerialization.isValidJSONObject([val]) || val is NSNumber || val is [Any] || val is [String: Any] {
                        responseObj["result"] = val
                    } else {
                        let repr = "\(val)"
                        if repr.count > 50_000 {
                            responseObj["result"] = String(repr.prefix(50_000)) + "\n... [truncated by Dino: result exceeded 50,000 chars]"
                        } else {
                            responseObj["result"] = repr
                        }
                    }
                } else {
                    responseObj["result"] = "undefined"
                    responseObj["isUndefined"] = true
                }
                sendJSON(connection: connection, object: responseObj, origin: origin)
            } catch {
                let nsErr = error as NSError
                var errMsg = nsErr.localizedDescription
                if let jsMsg = nsErr.userInfo["WKJavaScriptExceptionMessage"] as? String, !jsMsg.isEmpty {
                    errMsg = jsMsg
                }
                let isCSP = nsErr.domain == "WKErrorDomain" && (errMsg.contains("Content Security Policy") || errMsg.contains("CSP") || errMsg.contains("Refused to evaluate"))
                let isSyntax = errMsg.contains("SyntaxError") || errMsg.contains("Unexpected token")
                let errCode = isCSP ? "EVAL_CSP" : (isSyntax ? "SYNTAX_ERROR" : "EVAL_ERROR")
                if errMsg.count > 1024 {
                    errMsg = String(errMsg.prefix(1024)) + "... [truncated]"
                }
                sendError(connection: connection, status: "422 Unprocessable Content", code: errCode, message: errMsg, origin: origin)
            }
            return true

        default:
            return false
        }
    }

    func sendPendingDialogConflict(pending: Tab.PendingDialog, activeTab: Tab, connection: DinoConnection, origin: String?) {
        var pDict: [String: Any] = [
            "type": pending.type.rawValue,
            "message": pending.message
        ]
        if let def = pending.defaultText { pDict["defaultText"] = def }
        let msg = "Cannot evaluate script while a JavaScript \(pending.type.rawValue) dialog is pending ('\(pending.message)'). Handle it via /dialog first."
        sendJSON(connection: connection, status: "409 Conflict", object: [
            "success": false,
            "code": "PENDING_DIALOG",
            "error": msg,
            "hasPendingDialog": true,
            "lastDialog": (activeTab.lastDialog as Any?) ?? NSNull(),
            "pendingDialog": pDict
        ], origin: origin)
    }

    static func prepareEvalScript(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let statementPrefixes = [
            "return ", "return;", "return(", "throw ", "const ", "let ", "var ",
            "if ", "if(", "for ", "for(", "while ", "while(", "switch ", "switch(",
            "try ", "try{", "function ", "async function ", "class ", "}", "//", "/*"
        ]

        if trimmed.hasPrefix("(") || (!trimmed.contains(";") && !trimmed.contains("\n")) {
            if statementPrefixes.contains(where: { trimmed.hasPrefix($0) }) {
                return trimmed
            }
            return "return await (\(trimmed));"
        }

        let isMultiline = trimmed.contains("\n")
        let separator = isMultiline ? "\n" : "; "
        var parts = trimmed.split(separator: isMultiline ? "\n" : ";").map(String.init)
        while let tail = parts.last?.trimmingCharacters(in: .whitespacesAndNewlines), tail.isEmpty {
            parts.removeLast()
        }

        if let last = parts.last?.trimmingCharacters(in: .whitespacesAndNewlines),
           !last.isEmpty,
           !statementPrefixes.contains(where: { last.hasPrefix($0) }) {
            let cleanLast = last.hasSuffix(";") ? String(last.dropLast()) : last
            let prefix = parts.dropLast().joined(separator: separator)
            return prefix.isEmpty ? "return await (\(cleanLast));" : "\(prefix)\(separator)return await (\(cleanLast));"
        }
        return trimmed
    }
}
