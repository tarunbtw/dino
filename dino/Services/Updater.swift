//
//  Updater.swift
//  dino
//
//  Native, zero-dependency in-place auto-updater for macOS.
//  Modelled after the atomic sibling-swap architecture of officecommun.com/search.
//

import Foundation
import AppKit
import Combine
import CryptoKit
import Security

/// Orchestrates background checking, downloading, verifying, and in-place swapping of Dino releases.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    /// A release described by the remote feed.
    nonisolated struct Release: Codable, Equatable, Sendable {
        let version: String
        let build: Int
        let archive: URL
        var dmg: URL? = nil
        var sha256: String?
        var dmgSha256: String? = nil
        var ed25519Signature: String? = nil
        let notes: String?
        let minimumSystemVersion: String?

        var runsHere: Bool {
            guard let need = minimumSystemVersion else { return true }
            let parts = need.split(separator: ".").map { Int($0) ?? 0 }
            let least = OperatingSystemVersion(
                majorVersion: parts.count > 0 ? parts[0] : 0,
                minorVersion: parts.count > 1 ? parts[1] : 0,
                patchVersion: parts.count > 2 ? parts[2] : 0
            )
            return ProcessInfo.processInfo.isOperatingSystemAtLeast(least)
        }

        var isNewerThanCurrent: Bool {
            let comp = version.compare(Updater.currentVersion, options: .numeric)
            if comp == .orderedDescending { return true }
            if comp == .orderedSame && build > Updater.currentBuild { return true }
            return false
        }
    }

    /// Current progression state of the updater.
    enum Stage: Equatable {
        case none
        case checking
        case fetching(Release, progress: Double)
        case ready(Release)
        case waiting(Release)
        case failed(String)

        var isUpdating: Bool {
            switch self {
            case .checking, .fetching: return true
            default: return false
            }
        }
    }

    @Published private(set) var stage: Stage = .none
    @Published private(set) var checking: Bool = false
    @Published private(set) var lastChecked: Date? = nil
    @Published private(set) var statusMessage: String = ""

    nonisolated static var currentVersion: String {
        DinoVersion.currentVersion
    }

    nonisolated static var currentBuild: Int {
        DinoVersion.currentBuild
    }

    nonisolated static var isHomebrewManaged: Bool {
        let resolved = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        if resolved.contains("/Caskroom/") {
            return true
        }
        let appURL = URL(fileURLWithPath: "/Applications/Dino.app")
        if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: appURL.path),
           dest.contains("/Caskroom/") {
            return true
        }
        return false
    }

    nonisolated static var pinnedPublicKeyBase64: String? {
        if let env = ProcessInfo.processInfo.environment["DINO_SIGNING_PUBLIC_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !env.isEmpty {
            return env
        }
        if let plist = Bundle.main.object(forInfoDictionaryKey: "DinoReleaseSigningPublicKey") as? String {
            let trimmed = plist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    nonisolated static func signedPayload(version: String, build: Int, sha256: String, url: URL) -> Data {
        Data("\(version)|\(build)|\(sha256.lowercased())|\(url.absoluteString)".utf8)
    }

    nonisolated static func verifyFeedSignature(_ release: Release, publicKeyBase64: String) -> Bool {
        guard let sigB64 = release.ed25519Signature?.trimmingCharacters(in: .whitespacesAndNewlines),
              let sigData = Data(base64Encoded: sigB64),
              let keyData = Data(base64Encoded: publicKeyBase64),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let sha = release.sha256?.lowercased(), sha.count == 64 else {
            return false
        }
        let payload = signedPayload(version: release.version, build: release.build, sha256: sha, url: release.archive)
        return pubKey.isValidSignature(sigData, for: payload)
    }

    static let autoInstallKey = "dino.update.autoInstall"
    static let lastCheckedKey = "dino.update.lastChecked"

    var autoInstall: Bool {
        get {
            UserDefaults.standard.object(forKey: Self.autoInstallKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.autoInstallKey)
        }
    }

    /// Feed URL to query for new releases.
    nonisolated static var feedURL: URL {
        #if DEBUG
        if let env = ProcessInfo.processInfo.environment["DINO_FEED_URL"],
           let url = URL(string: env),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            return url
        }
        if let overrideStr = UserDefaults.standard.string(forKey: "dino.update.feedURL"),
           let url = URL(string: overrideStr),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            return url
        }
        #endif
        return URL(string: "https://raw.githubusercontent.com/tarunbtw/dino/main/appcast.json")!
    }

    private var hourlyTimer: Timer?

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            Swap.sweep()
        }
    }

    /// Called at launch: cleans any leftover swap, schedules hourly checks, and triggers initial lookup.
    func checkIfDue() {
        Swap.sweep()
        if hourlyTimer == nil {
            hourlyTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.checkIfDueNow()
                }
            }
            hourlyTimer?.tolerance = 300
        }
        check { _ in }
    }

    private func checkIfDueNow() {
        let last = UserDefaults.standard.object(forKey: Self.lastCheckedKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 3000 else { return }
        check { _ in }
    }

    static var isDevelopmentBuild: Bool {
        #if DEBUG
        return true
        #else
        let path = Bundle.main.bundleURL.path
        return path.contains("/DerivedData/") || path.contains("/Build/Products/") || path.contains("/target/")
        #endif
    }

    private func presentAlert(_ alert: NSAlert, onDismiss: @escaping (NSApplication.ModalResponse) -> Void = { _ in }) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: onDismiss)
        } else {
            let response = alert.runModal()
            onDismiss(response)
        }
    }

    /// Manual user action (menu bar or settings).
    func checkByHand(showAlerts: Bool = true) {
        if case .ready(let next) = stage {
            statusMessage = "Dino \(next.version) is ready — relaunch to use it"
            if showAlerts {
                let alert = NSAlert()
                alert.messageText = "Dino \(next.version) is Ready"
                alert.informativeText = "The update has been downloaded and verified. Relaunch Dino now to start using the new version."
                alert.alertStyle = .informational
                alert.addButton(withTitle: "Relaunch Now")
                alert.addButton(withTitle: "Later")
                presentAlert(alert) { [weak self] response in
                    if response == .alertFirstButtonReturn {
                        self?.relaunch()
                    }
                }
            }
            return
        }

        if case .fetching(let next, let progress) = stage {
            statusMessage = "Downloading Dino \(next.version) (\(Int(progress * 100))%)..."
            if showAlerts {
                let alert = NSAlert()
                alert.messageText = "Downloading Dino \(next.version)"
                alert.informativeText = "An update is currently being downloaded in the background (\(Int(progress * 100))%)."
                alert.alertStyle = .informational
                alert.addButton(withTitle: "OK")
                presentAlert(alert)
            }
            return
        }

        guard !checking else { return }
        statusMessage = "Checking for updates..."
        check { [weak self] found in
            guard let self = self else { return }
            if let release = found {
                self.statusMessage = "Dino \(release.version) is available"
                if showAlerts {
                    let alert = NSAlert()
                    alert.messageText = "Dino \(release.version) is Available!"
                    var msg = "A new version of Dino is available (Version \(release.version), Build \(release.build)).\n"
                    if let notes = release.notes, !notes.isEmpty {
                        msg += "\nRelease Notes:\n\(notes)"
                    }
                    if Self.isHomebrewManaged {
                        msg += "\n\nManaged via Homebrew Cask. Run: brew upgrade --cask dino"
                        alert.informativeText = msg
                        alert.alertStyle = .informational
                        alert.addButton(withTitle: "Copy Brew Command")
                        alert.addButton(withTitle: "Later")
                        self.presentAlert(alert) { response in
                            if response == .alertFirstButtonReturn {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("brew upgrade --cask dino", forType: .string)
                            }
                        }
                        return
                    }
                    if Self.isDevelopmentBuild {
                        msg += "\n\nNote: Running a development/debug build. In-place auto-update applies to releases installed in /Applications."
                    }
                    alert.informativeText = msg
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: "Download & Install")
                    alert.addButton(withTitle: "Later")
                    self.presentAlert(alert) { [weak self] response in
                        if response == .alertFirstButtonReturn {
                            self?.take(release)
                        }
                    }
                }
            } else {
                self.statusMessage = "Dino is up to date (\(Self.currentVersion))"
                if showAlerts {
                    let alert = NSAlert()
                    alert.messageText = "You're Up to Date!"
                    var msg = "Dino \(Self.currentVersion) (Build \(Self.currentBuild)) is currently the newest version available."
                    if Self.isDevelopmentBuild {
                        msg += "\n\n(Running a Development/Debug build — in-place updates apply to releases in /Applications.)"
                    }
                    alert.informativeText = msg
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: "OK")
                    self.presentAlert(alert)
                }
            }
        }
    }

    /// Fetches the feed and transitions stage.
    func check(then done: @escaping (Release?) -> Void = { _ in }) {
        guard !checking else { return }
        checking = true
        stage = .checking
        Task { [weak self] in
            guard let self = self else { return }
            let found = await Self.fetchFeed()
            self.checking = false
            self.lastChecked = Date()
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckedKey)

            guard let found = found, found.isNewerThanCurrent, found.runsHere else {
                if case .ready = self.stage {} else { self.stage = .none }
                done(nil)
                return
            }

            done(found)
            if Self.isHomebrewManaged {
                self.stage = .waiting(found)
                self.statusMessage = "Dino \(found.version) available via Homebrew (brew upgrade --cask dino)"
                return
            }
            if self.autoInstall {
                self.take(found)
            } else {
                self.stage = .waiting(found)
                self.statusMessage = "Dino \(found.version) is available"
            }
        }
    }

    /// Triggers download and atomic swap for an approved release.
    func install() {
        guard case .waiting(let release) = stage else { return }
        take(release)
    }

    private func take(_ release: Release) {
        switch stage {
        case .fetching, .ready: return
        default: break
        }
        stage = .fetching(release, progress: 0.0)
        statusMessage = "Downloading Dino \(release.version)..."

        Task.detached(priority: .utility) { [weak self] in
            do {
                try await Swap.install(release) { progress in
                    Task { @MainActor [weak self] in
                        if case .fetching = self?.stage {
                            self?.stage = .fetching(release, progress: progress)
                        }
                    }
                }
                await MainActor.run { [weak self] in
                    self?.stage = .ready(release)
                    self?.statusMessage = "Dino \(release.version) is ready — restart to use it"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.stage = .failed(error.localizedDescription)
                    self?.statusMessage = "Update failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Replaces running app cleanly: spawns a background waiter that monitors our PID,
    /// then calls NSApp.terminate(nil). Once the old process exits, the waiter opens the new Dino.app.
    func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let targetApp = Bundle.main.bundleURL.path
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = [
            "-c",
            "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; shift; exec \"$@\"",
            "sh",
            String(pid),
            "/usr/bin/open",
            targetApp
        ]
        try? waiter.run()
        NSApp.terminate(nil)
    }

    private static func fetchFeed() async -> Release? {
        var request = URLRequest(url: feedURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["version"] as? String,
              let build = (json["build"] as? Int) ?? Int(json["build"] as? String ?? ""),
              let urlStr = json["url"] as? String, let archiveURL = URL(string: urlStr)
        else {
            return nil
        }

        let sha = (json["sha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dmgSha = (json["dmgSha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let edSig = (json["ed25519Signature"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = (json["notes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let minSys = json["minimumSystemVersion"] as? String
        var dmgURL: URL? = nil
        if let dmgStr = json["dmg"] as? String {
            dmgURL = URL(string: dmgStr)
        }

        return Release(
            version: version,
            build: build,
            archive: archiveURL,
            dmg: dmgURL,
            sha256: (sha?.isEmpty == false) ? sha : nil,
            dmgSha256: (dmgSha?.isEmpty == false) ? dmgSha : nil,
            ed25519Signature: (edSig?.isEmpty == false) ? edSig : nil,
            notes: (notes?.isEmpty == false) ? notes : nil,
            minimumSystemVersion: minSys
        )
    }
}

// MARK: - Atomic Swap Engine

private nonisolated enum Swap {
    enum Refused: LocalizedError {
        case readOnly
        case homebrewManaged
        case insecureTransport
        case missingChecksum
        case download(String)
        case hashMismatch
        case archive(String)
        case plistCorrupt
        case wrongApp(expected: String, got: String)
        case notNewer(installed: Int, incoming: Int)
        case moveFailed(String)
        case signatureInvalid(String)

        var errorDescription: String? {
            switch self {
            case .readOnly:
                return "The application directory is not writable (e.g. read-only volume or translocated)."
            case .homebrewManaged:
                return "Managed via Homebrew Cask. Run 'brew upgrade --cask dino' to update safely."
            case .insecureTransport:
                return "Refused update archive URL: HTTPS is required."
            case .missingChecksum:
                return "Update manifest is missing a valid 64-character SHA-256 checksum."
            case .download(let msg):
                return "Failed to download update archive: \(msg)"
            case .hashMismatch:
                return "Downloaded archive checksum (SHA-256) did not match feed manifest."
            case .archive(let msg):
                return "Failed to unpack application archive: \(msg)"
            case .plistCorrupt:
                return "Incoming application bundle Info.plist is unreadable or missing."
            case .wrongApp(let exp, let got):
                return "Incoming bundle identifier '\(got)' does not match expected '\(exp)'."
            case .notNewer(let inst, let inc):
                return "Incoming build (\(inc)) is not newer than currently installed build (\(inst))."
            case .moveFailed(let msg):
                return "Could not swap application bundles: \(msg)"
            case .signatureInvalid(let msg):
                return "Incoming application bundle signature validation failed: \(msg)"
            }
        }
    }

    /// Running app bundle URL (e.g. /Applications/Dino.app).
    static var target: URL { Bundle.main.bundleURL }

    /// Sibling bundle set aside during swap (e.g. /Applications/Dino.app.old).
    static var aside: URL {
        target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".old")
    }

    /// Performs streaming download, checksum validation, extraction, integrity checking, and atomic swap.
    static func install(_ release: Updater.Release, onProgress: @escaping (Double) -> Void) async throws {
        guard !Updater.isHomebrewManaged else {
            throw Refused.homebrewManaged
        }
        guard release.archive.scheme?.lowercased() == "https" else {
            throw Refused.insecureTransport
        }
        guard let expected = release.sha256?.lowercased(),
              expected.count == 64,
              expected.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) })
        else {
            throw Refused.missingChecksum
        }
        if let pinnedKey = Updater.pinnedPublicKeyBase64 {
            guard Updater.verifyFeedSignature(release, publicKeyBase64: pinnedKey) else {
                throw Refused.signatureInvalid("Feed Ed25519 signature verification failed")
            }
        } else if release.ed25519Signature != nil {
            throw Refused.signatureInvalid("Release feed carries an Ed25519 signature but no pinned public key is configured")
        }

        let files = FileManager.default
        let appDir = target.deletingLastPathComponent()

        guard files.isWritableFile(atPath: appDir.path) else {
            throw Refused.readOnly
        }

        // Create scratch folder on the same volume as target to ensure atomic APFS renames
        let scratch = (try? files.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: target,
            create: true
        )) ?? files.temporaryDirectory.appendingPathComponent("dino-update-\(release.build)-\(UUID().uuidString)", isDirectory: true)

        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }

        let zip = scratch.appendingPathComponent("Dino.zip")
        try await download(release.archive, to: zip, onProgress: onProgress)

        // Validate mandatory SHA-256
        let actual = try digest(of: zip)
        guard actual == expected else {
            throw Refused.hashMismatch
        }

        // Extract with ditto (preserves all permissions and extended attributes without Gatekeeper flags)
        let unpacked = scratch.appendingPathComponent("unpacked", isDirectory: true)
        try extract(zip, into: unpacked)

        guard let fresh = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" })
        else {
            throw Refused.archive("No .app bundle discovered inside archive")
        }

        // Verify incoming bundle
        try verify(fresh)

        // Strip quarantine attributes so the fresh bundle runs immediately without gatekeeper friction
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-r", "-d", "com.apple.quarantine", fresh.path]
        try? xattr.run()
        xattr.waitUntilExit()

        // Perform the atomic rename swap
        try swap(fresh)
    }

    static func download(_ url: URL, to file: URL, onProgress: @escaping (Double) -> Void) async throws {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 120

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw Refused.download("Server responded with HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        let expectedLength = response.expectedContentLength
        FileManager.default.createFile(atPath: file.path, contents: nil)
        guard let fileHandle = try? FileHandle(forWritingTo: file) else {
            throw Refused.download("Failed to open local destination for writing")
        }
        defer { try? fileHandle.close() }

        var written: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)

        for try await byte in asyncBytes {
            buffer.append(byte)
            written += 1
            if buffer.count >= 64 * 1024 {
                try fileHandle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0 {
                    onProgress(Double(written) / Double(expectedLength))
                }
            }
        }
        if !buffer.isEmpty {
            try fileHandle.write(contentsOf: buffer)
        }
        onProgress(1.0)
    }

    static func digest(of file: URL) throws -> String {
        guard let hex = DownloadManager.computeSHA256(for: file) else {
            throw Refused.archive("Failed to compute SHA-256 digest for \(file.lastPathComponent)")
        }
        return hex
    }

    static func extract(_ zip: URL, into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, folder.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw Refused.archive("ditto exited with status \(ditto.terminationStatus)")
        }
    }

    static func verify(_ bundle: URL) throws {
        let plistURL = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            throw Refused.plistCorrupt
        }

        let currentId = Bundle.main.bundleIdentifier ?? "tarun.dino"
        let incomingId = (info["CFBundleIdentifier"] as? String) ?? ""
        guard !currentId.isEmpty, incomingId == currentId else {
            throw Refused.wrongApp(expected: currentId, got: incomingId)
        }

        let incomingVersion = (info["CFBundleShortVersionString"] as? String) ?? ""
        let incomingBuild = Int(info["CFBundleVersion"] as? String ?? "") ?? 0
        let isNewer: Bool = {
            let comp = incomingVersion.compare(Updater.currentVersion, options: .numeric)
            if comp == .orderedDescending { return true }
            if comp == .orderedSame && incomingBuild > Updater.currentBuild { return true }
            return false
        }()
        guard isNewer else {
            throw Refused.notNewer(installed: Updater.currentBuild, incoming: incomingBuild)
        }

        var staticCode: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(bundle as CFURL, [], &staticCode)
        var hostCode: SecCode?
        let hostIsSigned = SecCodeCopySelf([], &hostCode) == errSecSuccess
        if hostIsSigned {
            guard status == errSecSuccess, let code = staticCode else {
                throw Refused.signatureInvalid("Incoming bundle is unsigned (status \(status))")
            }
            var hostStaticCode: SecStaticCode?
            _ = SecCodeCopyStaticCode(hostCode!, [], &hostStaticCode)
            var hostInfo: CFDictionary?
            let hostTeam = hostStaticCode.flatMap { hCode -> String? in
                guard SecCodeCopySigningInformation(hCode, SecCSFlags(rawValue: kSecCSSigningInformation), &hostInfo) == errSecSuccess else {
                    return nil
                }
                return (hostInfo as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
            }
            var requirement: SecRequirement?
            if hostTeam != nil, let hCode = hostStaticCode {
                _ = SecCodeCopyDesignatedRequirement(hCode, [], &requirement)
            }
            let validity = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement)
            guard validity == errSecSuccess else {
                throw Refused.signatureInvalid("Code signature check failed (status \(validity))")
            }
        } else if status == errSecSuccess, let code = staticCode {
            let validity = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil)
            guard validity == errSecSuccess else {
                throw Refused.signatureInvalid("Code signature check failed (status \(validity))")
            }
        }
    }

    static func swap(_ fresh: URL) throws {
        let files = FileManager.default
        sweep()
        guard !files.fileExists(atPath: aside.path) else {
            throw Refused.moveFailed("Stale .old directory could not be cleared")
        }

        do {
            _ = try files.replaceItemAt(
                target,
                withItemAt: fresh,
                backupItemName: aside.lastPathComponent,
                options: .withoutDeletingBackupItem
            )
        } catch {
            throw Refused.moveFailed("Could not replace bundle atomically: \(error.localizedDescription)")
        }
    }

    /// Removes leftover .old sibling bundle from prior update once old process has exited.
    static func sweep() {
        let plistURL = aside.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String,
              id == (Bundle.main.bundleIdentifier ?? "tarun.dino")
        else {
            return
        }
        try? FileManager.default.removeItem(at: aside)
    }
}
