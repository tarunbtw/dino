//
//  DinoMCPTransport.swift
//  dino
//
//  Created by tarun on 16/10/26.
//

import Foundation

nonisolated extension DinoMCPServer {
    static var port: Int {
        if let envStr = ProcessInfo.processInfo.environment["DINO_AGENT_PORT"],
           let p = Int(envStr) {
            return p
        }
        return Int(DinoAgentServer.defaultPort)
    }

    static func loadToken() -> String? {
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

    static func encodeQuery(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }


    static func requestKey(for id: Any?) -> String? {
        guard let id = id else { return nil }
        if let s = id as? String { return "s:\(s)" }
        if let n = id as? NSNumber { return "n:\(n.stringValue)" }
        return "\(id)"
    }


    // MARK: - Unified IPC Transport (Local POSIX Unix Socket with Loopback HTTP Fallback)

    static func callDinoTransport(method: String, path: String, body: [String: Any]? = nil) -> (Data?, String?, Int, String?) {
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

    static func callDino(method: String, path: String, body: [String: Any]? = nil, completion: @escaping (Any?, String?) -> Void) {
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

    static func callDinoRaw(method: String, path: String, body: [String: Any]? = nil, completion: @escaping (Data?, String?, Int, String?) -> Void) {
        let (data, contentType, statusCode, error) = callDinoTransport(method: method, path: path, body: body)
        completion(data, contentType, statusCode, error)
    }

    static func respondTool(id: Any?, res: Any?, error: String?) {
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

    static func sendToolText(id: Any?, text: String, isError: Bool = false) {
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

    static func sendResponse(id: Any?, result: Any) {
        var msg: [String: Any] = [
            "jsonrpc": "2.0",
            "result": result
        ]
        if let id = id { msg["id"] = id }
        outputJSON(msg)
    }

    static func sendError(id: Any?, code: Int, message: String) {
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


    static func outputJSON(_ obj: [String: Any]) {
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

}
