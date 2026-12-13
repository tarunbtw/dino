//
//  AgentPlaybookManager.swift
//  dino
//
//  Created by tarun on 15/10/26.
//

import Foundation
import Combine

/// Manages deterministic macro playbooks and action trajectories.
/// Enables recording repetitive browser flows and replaying them with zero token consumption.
@MainActor
final class AgentPlaybookManager: ObservableObject {
    static let shared = AgentPlaybookManager()

    @Published var isRecording: Bool = false
    @Published var activeRecordingName: String = ""
    @Published var recordedActions: [DinoAction] = []
    @Published var savedPlaybookNames: [String] = []

    private let playbooksDir: URL

    private init() {
        let home = DinoVersion.homeDirectoryURL
        self.playbooksDir = home.appendingPathComponent(".dino/playbooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: playbooksDir, withIntermediateDirectories: true)
        refreshSavedList()
    }

    func refreshSavedList() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: playbooksDir, includingPropertiesForKeys: nil) else { return }
        self.savedPlaybookNames = files
            .filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    func startRecording(name: String = "playbook") {
        self.activeRecordingName = name.isEmpty ? "playbook_\(Int(Date().timeIntervalSince1970))" : name
        self.recordedActions = []
        self.isRecording = true
    }

    func record(action: DinoAction) {
        guard isRecording else { return }
        recordedActions.append(action)
    }

    @discardableResult
    func stopRecording() -> [DinoAction] {
        guard isRecording else { return [] }
        isRecording = false
        let name = activeRecordingName
        let actions = recordedActions
        save(name: name, actions: actions)
        return actions
    }

    func playbookFileURL(for name: String) -> URL? {
        guard !name.contains("/"), !name.contains("\\") else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix(".") else {
            return nil
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_. "))
        guard clean.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        let candidate = playbooksDir.appendingPathComponent("\(clean).json").standardizedFileURL
        let rootPath = playbooksDir.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedParent = candidate.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedParent == rootPath else { return nil }
        return candidate
    }

    func save(name: String, actions: [DinoAction]) {
        guard let fileURL = playbookFileURL(for: name) else { return }
        if let data = try? JSONEncoder().encode(actions) {
            try? data.write(to: fileURL, options: .atomic)
            refreshSavedList()
        }
    }

    func load(name: String) -> [DinoAction]? {
        guard let fileURL = playbookFileURL(for: name),
              let data = try? Data(contentsOf: fileURL),
              let actions = try? JSONDecoder().decode([DinoAction].self, from: data) else {
            return nil
        }
        return actions
    }

    @discardableResult
    func delete(name: String) -> Bool {
        guard let fileURL = playbookFileURL(for: name),
              FileManager.default.fileExists(atPath: fileURL.path) else { return false }
        do {
            try FileManager.default.removeItem(at: fileURL)
            refreshSavedList()
            return true
        } catch {
            return false
        }
    }

    /// Deterministically replays an action trajectory on the target tab with optional parameter interpolation.
    func replay(actions: [DinoAction], variables: [String: String] = [:], on tab: Tab) async throws -> (success: Bool, executed: Int, error: String?) {
        var count = 0
        for action in actions {
            let activeAction = action.interpolated(with: variables)
            var res = try await tab.performAction(activeAction)
            if !res.success, let sel = activeAction.selector, !sel.isEmpty, activeAction.target != sel {
                var fallbackAction = activeAction
                fallbackAction.target = sel
                res = try await tab.performAction(fallbackAction)
            }
            if !res.success {
                return (false, count, res.message)
            }
            count += 1
            // Natural settlement pause between deterministic replay steps
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        return (true, count, nil)
    }
}

