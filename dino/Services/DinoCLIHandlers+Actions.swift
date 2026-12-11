//
//  DinoCLIHandlers+Actions.swift
//  dino
//

import Foundation
import Darwin

extension DinoCLIClient {
    @discardableResult
    static func validateActionResponse(_ resp: HTTPResponse, command: String) throws -> [String: Any] {
        guard resp.statusCode == 200 else {
            var msg = resp.bodyString
            var code = "ERROR"
            if let json = resp.jsonObject {
                if let err = json["error"] as? String {
                    msg = err
                } else if let m = json["message"] as? String {
                    msg = m
                }
                if let c = json["code"] as? String {
                    code = c
                }
            }
            emitError("dino \(command): [\(code)] \(msg)")
            throw CLIExitError(code: 1)
        }

        guard let json = resp.jsonObject else {
            return [:]
        }

        if let success = json["success"] as? Bool, !success {
            let msg = (json["message"] as? String) ?? (json["error"] as? String) ?? "Action failed"
            let code = (json["code"] as? String) ?? "ACTION_FAILED"
            emitError("dino \(command): [\(code)] \(msg)")
            throw CLIExitError(code: 1)
        }

        return json
    }


    static func handleClick(args: ParsedArgs, port: UInt16?, socketPath: String?, isDouble: Bool = false) throws {
        var posX: Double? = args.stringOption(["--x", "-x"]).flatMap(Double.init)
        var posY: Double? = args.stringOption(["--y", "-y"]).flatMap(Double.init)
        if let coords = args.stringOption(["--coords", "-c"]) {
            let parts = coords.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { posX = parts[0]; posY = parts[1] }
        }
        if let offset = args.stringOption(["--offset", "--offset-coords"]) {
            let parts = offset.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { posX = parts[0]; posY = parts[1] }
        }
        if let ox = args.stringOption(["--offset-x"]).flatMap(Double.init) { posX = ox }
        if let oy = args.stringOption(["--offset-y"]).flatMap(Double.init) { posY = oy }

        let ref = args.positionals.first
        guard (ref != nil && !ref!.isEmpty) || (posX != nil && posY != nil) else {
            emitError("dino click: element reference or coordinates are required (e.g. 'dino click e5' or 'dino click --coords 300,400')")
            throw CLIExitError(code: 1)
        }

        let isRight = args.boolFlag(["--right", "-r", "--context-menu"])
        let isDouble = isDouble || args.boolFlag(["--double", "-d"])
        let isNative = args.boolFlag(["--native"])
        let actionType = isRight ? "right_click" : (isDouble ? "dblclick" : "click")

        var bodyObj: [String: Any] = [
            "action": actionType,
            "type": actionType,
            "native": isNative
        ]
        if let r = ref, !r.isEmpty {
            bodyObj["elementId"] = r
            bodyObj["target"] = r
        }
        if let x = posX { bodyObj["x"] = x }
        if let y = posY { bodyObj["y"] = y }

        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        if let tid = resolvedTid {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino click: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        let json = try validateActionResponse(resp, command: "click")

        // Compound --wait support (e.g. dino click e5 --wait auto or dino click e5 --wait)
        let waitMode = args.stringOption(["--wait", "-w"]) ?? (args.boolFlag(["--wait", "-w"]) ? "auto" : nil)
        if let waitArg = waitMode {
            var waitBody: [String: Any] = ["mode": waitArg]
            if let tid = resolvedTid { waitBody["tabId"] = tid }
            if let wData = try? JSONSerialization.data(withJSONObject: waitBody) {
                let waitResp = try request(method: "POST", path: "/wait", body: wData, timeoutSeconds: 15, socketPath: socketPath, port: port)
                _ = try validateActionResponse(waitResp, command: "wait")
            }
        }

        var desc = isRight ? "Right-clicked" : (isDouble ? "Double-clicked" : "Clicked")
        if let obs = json["obscured"] as? Bool, obs {
            let interceptor = json["interceptedBy"] as? String
            let tag = interceptor != nil ? "<\(interceptor!)>" : "overlay"
            desc += " \(ref ?? "") (warning: obscured, intercepted by \(tag))"
        } else if let r = ref, !r.isEmpty {
            if let x = posX, let y = posY {
                desc += " \(r) offset (\(Int(x)), \(Int(y)))"
            } else {
                desc += " \(r)"
            }
        } else if let x = posX, let y = posY {
            desc += " at (\(Int(x)), \(Int(y)))"
        }
        emitOutput(desc)
        return
    }

    static func handleType(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard args.positionals.count >= 2 else {
            emitError("dino type: element reference and text are required (e.g. 'dino type e2 \"MacBook Pro\"')")
            throw CLIExitError(code: 1)
        }

        let ref = args.positionals[0]
        let text = args.positionals.dropFirst().joined(separator: " ")
        let isSubmit = args.boolFlag(["--submit", "--press-enter", "--enter", "--return"])
        let isClear = args.boolFlag(["--clear"])
        let isNative = args.boolFlag(["--native"])
        let pressKey = args.stringOption(["--press", "-p"]) ?? (args.boolFlag(["--press", "-p", "--press-enter", "--enter", "--return"]) ? "Enter" : nil)

        var bodyObj: [String: Any] = [
            "type": "type",
            "elementId": ref,
            "text": text,
            "submit": isSubmit || (pressKey?.lowercased() == "enter"),
            "clear": isClear,
            "native": isNative
        ]
        let tabArg = args.stringOption(["--tab"])
        let resolvedTid = try tabArg.flatMap { try resolveTabId($0, port: port, socketPath: socketPath) }
        if let tid = resolvedTid {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino type: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "type")

        // If extra key chord requested (and not already submitted via Enter)
        if let key = pressKey, key.lowercased() != "enter" {
            var pressObj: [String: Any] = ["type": "press", "key": key, "native": isNative]
            if let tid = resolvedTid { pressObj["tabId"] = tid }
            if let pData = try? JSONSerialization.data(withJSONObject: pressObj) {
                let pressResp = try request(method: "POST", path: "/action", body: pData, socketPath: socketPath, port: port)
                _ = try validateActionResponse(pressResp, command: "press")
            }
        }

        emitOutput("Typed into \(ref)")
        return
    }

    static func handlePress(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard let key = args.positionals.first, !key.isEmpty else {
            emitError("dino press: key chord is required (e.g. 'dino press Enter' or 'dino press Meta+A')")
            throw CLIExitError(code: 1)
        }

        let isNative = args.boolFlag(["--native"])
        var bodyObj: [String: Any] = [
            "type": "press",
            "key": key,
            "native": isNative
        ]
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino press: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "press")

        emitOutput("Pressed \(key)")
        return
    }

    static func handleDrag(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard args.positionals.count >= 2 else {
            emitError("dino drag: source and destination element references required (e.g. 'dino drag e3 e8')")
            throw CLIExitError(code: 1)
        }

        let fromRef = args.positionals[0]
        let toRef = args.positionals[1]
        let isNative = args.boolFlag(["--native"])

        var bodyObj: [String: Any] = [
            "type": "drag",
            "elementId": fromRef,
            "toElementId": toRef,
            "native": isNative
        ]
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino drag: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "drag")

        emitOutput("Dragged \(fromRef) to \(toRef)")
        return
    }

    static func handleHover(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var posX: Double? = args.stringOption(["--x", "-x"]).flatMap(Double.init)
        var posY: Double? = args.stringOption(["--y", "-y"]).flatMap(Double.init)
        if let coords = args.stringOption(["--coords", "-c"]) {
            let parts = coords.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { posX = parts[0]; posY = parts[1] }
        }
        if let offset = args.stringOption(["--offset", "--offset-coords"]) {
            let parts = offset.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { posX = parts[0]; posY = parts[1] }
        }
        if let ox = args.stringOption(["--offset-x"]).flatMap(Double.init) { posX = ox }
        if let oy = args.stringOption(["--offset-y"]).flatMap(Double.init) { posY = oy }

        let ref = args.positionals.first
        guard (ref != nil && !ref!.isEmpty) || (posX != nil && posY != nil) else {
            emitError("dino hover: element reference or coordinates required (e.g. 'dino hover e5' or 'dino hover --coords 300,400')")
            throw CLIExitError(code: 1)
        }

        let isNative = args.boolFlag(["--native"])
        var bodyObj: [String: Any] = [
            "action": "hover",
            "type": "hover",
            "native": isNative
        ]
        if let r = ref, !r.isEmpty {
            bodyObj["elementId"] = r
            bodyObj["target"] = r
        }
        if let x = posX { bodyObj["x"] = x }
        if let y = posY { bodyObj["y"] = y }

        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino hover: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "hover")

        if let r = ref, !r.isEmpty {
            if let x = posX, let y = posY {
                emitOutput("Hovered \(r) offset (\(Int(x)), \(Int(y)))")
            } else {
                emitOutput("Hovered \(r)")
            }
        } else if let x = posX, let y = posY {
            emitOutput("Hovered at (\(Int(x)), \(Int(y)))")
        } else {
            emitOutput("Hovered")
        }
        return
    }

    static func handleSelect(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard args.positionals.count >= 2 else {
            emitError("dino select: element reference and option value required (e.g. 'dino select e4 \"US\"')")
            throw CLIExitError(code: 1)
        }

        let ref = args.positionals[0]
        let val = args.positionals.dropFirst().joined(separator: " ")

        var bodyObj: [String: Any] = [
            "type": "selectOption",
            "elementId": ref,
            "optionValue": val,
            "optionText": val
        ]
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino select: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "select")

        emitOutput("Selected \"\(val)\" in \(ref)")
        return
    }

    static func handleScroll(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        var direction = "down"
        var amount: CGFloat = 300
        var targetElement: String? = args.stringOption(["--target", "-t", "--selector", "-s", "--to"])

        if args.positionals.count >= 2 && args.positionals[0].lowercased() == "to" {
            targetElement = args.positionals[1]
        } else if args.positionals.count == 1 {
            let first = args.positionals[0]
            if let num = Double(first) {
                amount = CGFloat(num)
            } else if ["down", "up", "left", "right", "top", "bottom"].contains(first.lowercased()) {
                direction = first.lowercased()
            } else {
                targetElement = first
            }
        } else if args.positionals.count >= 2 {
            direction = args.positionals[0].lowercased()
            if let num = Double(args.positionals[1]) {
                amount = CGFloat(num)
            }
        }

        let isNative = args.boolFlag(["--native", "-n"])

        var bodyObj: [String: Any] = [
            "type": "scroll",
            "direction": direction,
            "amount": amount,
            "native": isNative
        ]
        if let target = targetElement {
            bodyObj["target"] = target
        }
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino scroll: failed to encode action")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/action", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "scroll")

        if let target = targetElement {
            emitOutput("Scrolled \(target) into view")
        } else if direction == "top" || direction == "bottom" {
            emitOutput("Scrolled to \(direction)\(isNative ? " (native)" : "")")
        } else {
            emitOutput("Scrolled \(direction) \(Int(amount))px\(isNative ? " (native)" : "")")
        }
        return
    }


    static func handleUpload(args: ParsedArgs, port: UInt16?, socketPath: String?) throws {
        guard args.positionals.count >= 2 else {
            emitError("dino upload: element reference and file path(s) required (e.g. 'dino upload e3 document.pdf')")
            throw CLIExitError(code: 1)
        }

        let ref = args.positionals[0]
        let rawPaths = Array(args.positionals.dropFirst())

        var resolvedPaths: [String] = []
        let cwd = FileManager.default.currentDirectoryPath

        for p in rawPaths {
            let expanded = (p as NSString).expandingTildeInPath
            let fullPath = expanded.hasPrefix("/") ? expanded : (cwd as NSString).appendingPathComponent(expanded)
            guard FileManager.default.fileExists(atPath: fullPath) else {
                emitError("dino upload: file not found at path '\(fullPath)'")
                throw CLIExitError(code: 1)
            }
            resolvedPaths.append(fullPath)
        }

        var bodyObj: [String: Any] = [
            "elementId": ref,
            "paths": resolvedPaths
        ]
        if let tabArg = args.stringOption(["--tab"]),
           let tid = try resolveTabId(tabArg, port: port, socketPath: socketPath) {
            bodyObj["tabId"] = tid
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            emitError("dino upload: failed to encode upload payload")
            throw CLIExitError(code: 1)
        }

        let resp = try request(method: "POST", path: "/upload", body: bodyData, socketPath: socketPath, port: port)
        _ = try validateActionResponse(resp, command: "upload")

        emitOutput("Uploaded \(resolvedPaths.count) file(s) to \(ref)")
        return
    }

}
