//
//  DinoVersion.swift
//  dino
//
//  Single source of truth for Dino version and build metadata across the app, daemon, and CLI.
//

import Foundation

public nonisolated enum DinoVersion {
    public static let appName = "Dino"
    public static let version = "0.76"
    public static let build = "10"

    /// Resolves the actual runtime version string, inspecting the enclosing bundle if running from a symlinked CLI binary.
    public static var currentVersion: String {
        if let infoVer = resolvedBundle?.infoDictionary?["CFBundleShortVersionString"] as? String, !infoVer.isEmpty, infoVer != "0.1" {
            return infoVer
        }
        return version
    }

    /// Resolves the actual runtime build integer.
    public static var currentBuild: Int {
        if let buildStr = resolvedBundle?.infoDictionary?["CFBundleVersion"] as? String, let b = Int(buildStr) {
            return b
        }
        return Int(build) ?? 1
    }

    /// Returns the active home directory URL, honoring `$HOME` overrides for isolated CLI/agent runs.
    public static var homeDirectoryURL: URL {
        if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
            return URL(fileURLWithPath: (envHome as NSString).standardizingPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static var homeDirectoryPath: String {
        homeDirectoryURL.path
    }

    /// Expands a leading `~` or `~/` using `homeDirectoryPath` so `$HOME` overrides work consistently.
    public static func expandingTilde(in raw: String) -> String {
        if raw == "~" { return homeDirectoryPath }
        if raw.hasPrefix("~/") {
            return (homeDirectoryPath as NSString).appendingPathComponent(String(raw.dropFirst(2)))
        }
        return (raw as NSString).expandingTildeInPath
    }

    /// Resolves the canonical enclosing Dino.app bundle even when invoked via symlink or nested DinoWorker helper.
    public static var resolvedBundle: Bundle? {
        func unwrapWorkerBundle(_ url: URL) -> URL {
            if url.lastPathComponent == "DinoWorker.app" {
                return url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            }
            return url
        }

        if let dict = Bundle.main.infoDictionary, dict["CFBundleShortVersionString"] != nil {
            let mainURL = unwrapWorkerBundle(Bundle.main.bundleURL)
            if mainURL != Bundle.main.bundleURL, let parent = Bundle(url: mainURL) {
                return parent
            }
            return Bundle.main
        }
        // Try resolving real executable path and its enclosing .app bundle
        guard !CommandLine.arguments.isEmpty else { return Bundle.main }
        let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        // Dino.app/Contents/MacOS/dino -> 3 levels up is Dino.app
        let rawBundleURL = execURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let appBundleURL = unwrapWorkerBundle(rawBundleURL)
        if FileManager.default.fileExists(atPath: appBundleURL.appendingPathComponent("Contents/Info.plist").path) {
            return Bundle(url: appBundleURL)
        }
        if let fallback = Bundle(url: URL(fileURLWithPath: "/Applications/Dino.app")), fallback.infoDictionary?["CFBundleShortVersionString"] != nil {
            return fallback
        }
        return Bundle.main
    }
}
