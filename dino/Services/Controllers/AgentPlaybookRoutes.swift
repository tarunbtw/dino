//
//  AgentPlaybookRoutes.swift
//  dino
//
//  Created by tarun on 15/10/26.
//

import Foundation
import Network

extension DinoAgentServer {
    func handlePlaybookRoute(method: String, cleanPath: String, bodyData: Data?, queryItem: (String) -> String?, connection: DinoConnection, origin: String?) async -> Bool {
        let manager = AgentPlaybookManager.shared

        func validatedName(_ rawName: String?) -> String? {
            guard let rawName, !rawName.isEmpty, manager.playbookFileURL(for: rawName) != nil else {
                sendError(connection: connection, status: "400 Bad Request", code: "INVALID_PLAYBOOK_NAME", message: "Invalid playbook name '\(rawName ?? "")'", origin: origin)
                return nil
            }
            return rawName
        }

        switch (method, cleanPath) {
        case ("POST", "/playbook/record"):
            var name = "playbook_\(Int(Date().timeIntervalSince1970))"
            if let bodyData = bodyData,
               let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
               let n = json["name"] as? String, !n.isEmpty {
                name = n
            } else if let qn = queryItem("name"), !qn.isEmpty {
                name = qn
            }
            guard let validName = validatedName(name) else { return true }
            manager.startRecording(name: validName)
            sendJSON(connection: connection, object: [
                "success": true,
                "recording": true,
                "name": validName,
                "message": "Playbook recording started"
            ], origin: origin)
            return true

        case ("POST", "/playbook/stop"):
            let actions = manager.stopRecording()
            let encodedActions = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(actions))) ?? []
            sendJSON(connection: connection, object: [
                "success": true,
                "recording": false,
                "name": manager.activeRecordingName,
                "actionCount": actions.count,
                "actions": encodedActions
            ], origin: origin)
            return true

        case ("POST", "/playbook/replay"):
            let bodyJSON = bodyData.flatMap { !$0.isEmpty ? (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] : nil }
            guard let activeTab = requireTab(id: extractTabId(queryItem: queryItem, bodyJSON: bodyJSON), connection: connection, origin: origin) else { return true }
            var actionsToReplay: [DinoAction]? = nil
            var variables: [String: String] = [:]

            if let json = bodyJSON {
                if let vars = json["variables"] as? [String: String] ?? json["params"] as? [String: String] {
                    variables = vars
                }
                if let actionsArr = json["actions"] as? [[String: Any]],
                   let actData = try? JSONSerialization.data(withJSONObject: actionsArr) {
                    actionsToReplay = try? JSONDecoder().decode([DinoAction].self, from: actData)
                } else if let name = json["name"] as? String {
                    guard let validName = validatedName(name) else { return true }
                    actionsToReplay = manager.load(name: validName)
                }
            } else if let name = queryItem("name") {
                guard let validName = validatedName(name) else { return true }
                actionsToReplay = manager.load(name: validName)
            }

            guard let actions = actionsToReplay, !actions.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "NO_ACTIONS", message: "No actions or valid playbook name provided for replay", origin: origin)
                return true
            }

            do {
                let replayResult = try await manager.replay(actions: actions, variables: variables, on: activeTab)
                sendJSON(connection: connection, object: [
                    "success": replayResult.success,
                    "executed": replayResult.executed,
                    "total": actions.count,
                    "error": replayResult.error as Any? ?? NSNull()
                ], origin: origin)
            } catch {
                sendError(connection: connection, status: "500 Internal Server Error", code: "REPLAY_ERROR", message: error.localizedDescription, origin: origin)
            }
            return true

        case ("GET", "/playbook/list"):
            manager.refreshSavedList()
            sendJSON(connection: connection, object: [
                "success": true,
                "isRecording": manager.isRecording,
                "activeRecording": manager.activeRecordingName,
                "playbooks": manager.savedPlaybookNames
            ], origin: origin)
            return true

        case ("GET", "/playbook/export"):
            guard let rawName = queryItem("name"), !rawName.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_NAME", message: "Missing required 'name' query parameter", origin: origin)
                return true
            }
            guard let name = validatedName(rawName) else { return true }
            guard let actions = manager.load(name: name),
                  let data = try? JSONEncoder().encode(actions) else {
                sendError(connection: connection, status: "404 Not Found", code: "NOT_FOUND", message: "Playbook '\(name)' not found", origin: origin)
                return true
            }
            sendRaw(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", data: data, origin: origin)
            return true

        case ("DELETE", "/playbook"):
            var name = queryItem("name")
            if name == nil, let bodyData = bodyData,
               let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] {
                name = json["name"] as? String
            }
            guard let rawName = name, !rawName.isEmpty else {
                sendError(connection: connection, status: "400 Bad Request", code: "MISSING_NAME", message: "Missing required 'name'", origin: origin)
                return true
            }
            guard let playbookName = validatedName(rawName) else { return true }
            guard manager.delete(name: playbookName) else {
                sendError(connection: connection, status: "404 Not Found", code: "NOT_FOUND", message: "Playbook '\(playbookName)' not found", origin: origin)
                return true
            }
            sendJSON(connection: connection, object: [
                "success": true,
                "deleted": playbookName
            ], origin: origin)
            return true

        case ("GET", "/hitl/status"):
            guard let activeTab = requireTab(id: extractTabId(queryItem: queryItem), connection: connection, origin: origin) else { return true }
            let hitlStatus = await activeTab.checkHitlStatus()
            sendJSON(connection: connection, object: [
                "success": true,
                "isHitlActive": activeTab.isHitlActive,
                "challengeType": activeTab.hitlChallengeType as Any? ?? NSNull(),
                "detected": hitlStatus.detected,
                "type": hitlStatus.type as Any? ?? NSNull(),
                "resolved": hitlStatus.resolved
            ], origin: origin)
            return true

        case ("POST", "/hitl/resolve"):
            let bodyJSON = bodyData.flatMap { !$0.isEmpty ? (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] : nil }
            guard let activeTab = requireTab(id: extractTabId(queryItem: queryItem, bodyJSON: bodyJSON), connection: connection, origin: origin) else { return true }
            activeTab.isHitlActive = false
            activeTab.hitlChallengeType = nil
            sendJSON(connection: connection, object: [
                "success": true,
                "resolved": true,
                "message": "Human-in-the-loop challenge resolved and automation unblocked"
            ], origin: origin)
            return true

        default:
            return false
        }
    }
}

