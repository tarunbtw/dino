//
//  DinoCLIHandlers+Perception.swift
//  dino
//

import Foundation
import Darwin

extension DinoCLIClient {
    static func handleSnap(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryItems: [String] = []

        let isJson = args.boolFlag(["--json", "-j"])
        queryItems.append("mode=\(isJson ? "json" : "text")")

        if args.boolFlag(["--all"]) {
            queryItems.append("viewportOnly=false")
            if args.stringOption(["--limit"]) == nil {
                queryItems.append("unrestricted=true")
            }
        } else if args.boolFlag(["--viewport", "-v", "--viewportOnly"]) {
            queryItems.append("viewportOnly=true")
        }
        if let target = args.stringOption(["--target", "-t"]) {
            queryItems.append("target=\(encodeQueryComponent(target))")
        }
        if let role = args.stringOption(["--role", "-r"]) {
            queryItems.append("role=\(encodeQueryComponent(role))")
        }
        if let text = args.stringOption(["--text"]) {
            queryItems.append("text=\(encodeQueryComponent(text))")
        }
        if let depth = args.stringOption(["--depth"]) {
            queryItems.append("depth=\(encodeQueryComponent(depth))")
        }
        if let limit = args.stringOption(["--limit"]) {
            queryItems.append("limit=\(encodeQueryComponent(limit))")
        } else if !args.boolFlag(["--all"]) {
            queryItems.append("limit=50")
        }
        if let offset = args.stringOption(["--offset"]) {
            queryItems.append("offset=\(encodeQueryComponent(offset))")
        }
        if args.boolFlag(["--track"]) {
            queryItems.append("track=true")
        }
        if args.boolFlag(["--coords"]) {
            queryItems.append("coords=true")
        }
        if args.boolFlag(["--unrestricted", "--force", "-u"]) {
            queryItems.append("unrestricted=true")
        }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            queryItems.append("tabId=\(encodeQueryComponent(tid))")
        }

        let path = "/snapshot?" + queryItems.joined(separator: "&")
        let resp = try request(method: "GET", path: path, socketPath: socketPath, port: port)

        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino snap: \(errMsg)")
            throw CLIExitError(code: 1)
        }

        if isJson {
            emitOutput(resp.bodyString)
            return
        }

        guard let json = resp.jsonObject else {
            emitOutput(resp.bodyString)
            return
        }

        if let warning = json["warning"] as? String {
            emitError("warning: \(warning)")
        }

        if let summary = json["summary"] as? String {
            emitOutput(summary)
            return
        } else {
            emitOutput(resp.bodyString)
            return
        }
    }

    static func handleDiff(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryItems: [String] = []

        let isJson = args.boolFlag(["--json", "-j"])
        if isJson {
            queryItems.append("mode=json")
        }

        let vpOnly = args.boolFlag(["--viewport", "-v"])
        if vpOnly {
            queryItems.append("viewportOnly=true")
        }

        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            queryItems.append("tabId=\(encodeQueryComponent(tid))")
        }

        let path = queryItems.isEmpty ? "/diff" : "/diff?" + queryItems.joined(separator: "&")
        let resp = try request(method: "GET", path: path, socketPath: socketPath, port: port)

        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino diff: \(errMsg)")
            throw CLIExitError(code: 1)
        }

        if isJson {
            emitOutput(resp.bodyString)
            return
        }

        guard let json = resp.jsonObject else {
            emitOutput(resp.bodyString)
            return
        }

        if let summary = json["summary"] as? String {
            emitOutput(summary)
            return
        } else {
            emitOutput(resp.bodyString)
            return
        }
    }


    static func handleFind(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        let query = args.positionals.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let role = args.stringOption(["--role", "-r"])
        let selector = args.stringOption(["--selector", "-s"])
        let textOpt = args.stringOption(["--text"])
        let refOnly = args.boolFlag(["--ref-only"])
        let vpOnly = args.boolFlag(["--viewport", "-v", "--viewportOnly"])

        var bodyObj: [String: Any] = [:]
        if !query.isEmpty && textOpt == nil && selector == nil {
            if query.hasPrefix("#") || query.hasPrefix(".") || query.hasPrefix("[") {
                bodyObj["selector"] = query
            } else {
                bodyObj["text"] = query
            }
        }
        if let r = role { bodyObj["role"] = r }
        if let s = selector { bodyObj["selector"] = s }
        if let t = textOpt { bodyObj["text"] = t }
        if vpOnly { bodyObj["viewportOnly"] = true }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino find: failed to encode find payload")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/find", body: bodyData, socketPath: socketPath, port: port)
        if resp.statusCode == 404 {
            emitError("dino find: element not found")
            throw CLIExitError(code: 1)
        }
        guard let json = resp.jsonObject, let success = json["success"] as? Bool, success,
              let ref = json["ref"] as? String else {
            _ = try validateActionResponse(resp, command: "find")
            throw CLIExitError(code: 1)
        }

        if refOnly {
            emitOutput(ref)
        } else {
            let roleStr = json["role"] as? String ?? "generic"
            let tagStr = json["tag"] as? String ?? ""
            let textStr = DinoDOMSanitizer.stripBreakoutTokens(
                DinoDOMSanitizer.sanitize(text: json["text"] as? String ?? "")
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = textStr.count > 40 ? String(textStr.prefix(37)) + "..." : textStr
            emitOutput(DinoDOMSanitizer.wrapUntrusted("[\(ref)] role: \(roleStr) tag: <\(tagStr)> text: \"\(snippet)\"", source: "find"))
        }
        return
    }


    static func handleShot(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryItems: [String] = []

        let isLabeled = args.boolFlag(["--labeled", "-l"])
        if isLabeled {
            queryItems.append("labeled=true")
        }
        let isCrop = args.boolFlag(["--crop", "--som-crop"])
        if isCrop {
            queryItems.append("somCrop=true")
        }
        if let el = args.stringOption(["--element", "-e"]) {
            queryItems.append("elementId=\(encodeQueryComponent(el))")
        }
        if let clip = args.stringOption(["--clip", "-c"]) {
            queryItems.append("clip=\(encodeQueryComponent(clip))")
        }
        if let scaleVal = args.stringOption(["--scale"]) {
            queryItems.append("scale=\(encodeQueryComponent(scaleVal))")
        }
        if args.boolFlag(["--full-page", "--fullpage"]) {
            queryItems.append("fullPage=true")
        }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            queryItems.append("tabId=\(encodeQueryComponent(tid))")
        }

        let path = queryItems.isEmpty ? "/screenshot" : "/screenshot?" + queryItems.joined(separator: "&")
        let resp = try request(method: "GET", path: path, timeoutSeconds: 30, socketPath: socketPath, port: port)

        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino shot: \(errMsg)")
            throw CLIExitError(code: 1)
        }

        let outTarget = args.positionals.first

        if outTarget == "-" {
            resp.body.withUnsafeBytes { rawBuffer in
                if let base = rawBuffer.baseAddress {
                    var totalWritten = 0
                    while totalWritten < rawBuffer.count {
                        let written = Darwin.write(STDOUT_FILENO, base + totalWritten, rawBuffer.count - totalWritten)
                        if written <= 0 { break }
                        totalWritten += written
                    }
                }
            }
            return
        }

        let destinationPath: String
        if let custom = outTarget, !custom.isEmpty {
            destinationPath = DinoVersion.expandingTilde(in: custom)
        } else {
            let home = DinoVersion.homeDirectoryPath
            let shotDir = "\(home)/.dino/screenshots"
            try? FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true, attributes: [
                .posixPermissions: 0o700
            ])
            let timestamp = Int(Date().timeIntervalSince1970)
            destinationPath = "\(shotDir)/shot-\(timestamp).png"
        }

        let parentDir = (destinationPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: parentDir, withIntermediateDirectories: true)

        do {
            try resp.body.write(to: URL(fileURLWithPath: destinationPath))
            emitOutput(destinationPath)
            return
        } catch {
            emitError("dino shot: failed to write image to \(destinationPath): \(error.localizedDescription)")
            throw CLIExitError(code: 1)
        }
    }

    static func handlePdf(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryItems: [String] = []

        if let clip = args.stringOption(["--clip", "-c"]) {
            queryItems.append("clip=\(encodeQueryComponent(clip))")
        }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            queryItems.append("tabId=\(encodeQueryComponent(tid))")
        }

        let path = queryItems.isEmpty ? "/pdf" : "/pdf?" + queryItems.joined(separator: "&")
        let resp = try request(method: "GET", path: path, timeoutSeconds: 30, socketPath: socketPath, port: port)

        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino pdf: \(errMsg)")
            throw CLIExitError(code: 1)
        }

        let outTarget = args.positionals.first

        if outTarget == "-" {
            resp.body.withUnsafeBytes { rawBuffer in
                if let base = rawBuffer.baseAddress {
                    var totalWritten = 0
                    while totalWritten < rawBuffer.count {
                        let written = Darwin.write(STDOUT_FILENO, base + totalWritten, rawBuffer.count - totalWritten)
                        if written <= 0 { break }
                        totalWritten += written
                    }
                }
            }
            return
        }

        let destinationPath: String
        if let custom = outTarget, !custom.isEmpty {
            destinationPath = DinoVersion.expandingTilde(in: custom)
        } else {
            let home = DinoVersion.homeDirectoryPath
            let pdfDir = "\(home)/.dino/pdfs"
            try? FileManager.default.createDirectory(atPath: pdfDir, withIntermediateDirectories: true, attributes: [
                .posixPermissions: 0o700
            ])
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            destinationPath = "\(pdfDir)/dino-doc-\(df.string(from: Date())).pdf"
        }

        let url = URL(fileURLWithPath: destinationPath)
        let dir = url.deletingLastPathComponent().path
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: 0o700
        ])

        do {
            try resp.body.write(to: url, options: .atomic)
            emitOutput(destinationPath)
            return
        } catch {
            emitError("dino pdf: Failed to write PDF file: \(error.localizedDescription)")
            throw CLIExitError(code: 1)
        }
    }


    static func handleExtract(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var queryItems: [String] = []

        if let mode = args.stringOption(["--mode", "-m"]) {
            queryItems.append("mode=\(encodeQueryComponent(mode))")
        }
        if let sel = args.positionals.first, !sel.isEmpty {
            queryItems.append("selector=\(encodeQueryComponent(sel))")
        }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            queryItems.append("tabId=\(encodeQueryComponent(tid))")
        }

        let path = queryItems.isEmpty ? "/extract" : "/extract?" + queryItems.joined(separator: "&")
        let resp = try request(method: "GET", path: path, timeoutSeconds: 30, socketPath: socketPath, port: port)

        guard resp.statusCode == 200 else {
            let errMsg = (resp.jsonObject?["error"] as? String) ?? resp.bodyString
            emitError("dino extract: \(errMsg)")
            throw CLIExitError(code: 1)
        }

        let rawExtract: String
        if let json = resp.jsonObject, let data = json["data"] {
            if let prettyData = try? JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted]),
               let prettyStr = String(data: prettyData, encoding: .utf8) {
                rawExtract = prettyStr
            } else {
                rawExtract = "\(data)"
            }
        } else {
            rawExtract = resp.bodyString
        }
        if args.boolFlag(["--json", "-j"]) {
            emitOutput(DinoDOMSanitizer.stripBreakoutTokens(DinoDOMSanitizer.sanitize(text: rawExtract)))
        } else {
            emitOutput(DinoDOMSanitizer.wrapUntrusted(rawExtract, source: "extract"))
        }
        return
    }

}
