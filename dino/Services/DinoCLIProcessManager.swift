//
//  DinoCLIProcessManager.swift
//  dino
//

import Foundation
import AppKit

extension DinoCLIManager {
    nonisolated static var dinoDirectory: String {
        let home = DinoVersion.homeDirectoryPath
        return "\(home)/.dino"
    }

    nonisolated static var workersDirectory: String {
        return "\(dinoDirectory)/workers"
    }

    nonisolated static var guiPidFilePath: String {
        return "\(dinoDirectory)/dino-gui.pid"
    }

    nonisolated static var legacyPidFilePath: String {
        return "\(dinoDirectory)/dino.pid"
    }

    nonisolated static var pidFilePath: String {
        return legacyPidFilePath
    }

    nonisolated static var logFilePath: String {
        return "\(dinoDirectory)/dino.log"
    }

    /// Resolves the canonical .app bundle URL regardless of symlink or nested DinoWorker helper paths.
    nonisolated static var appBundleURL: URL {
        if let bundle = DinoVersion.resolvedBundle, bundle.bundleURL.pathExtension == "app" {
            return bundle.bundleURL
        }
        let fallback = URL(fileURLWithPath: "/Applications/Dino.app")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return Bundle.main.bundleURL
    }

    /// Prefers the LSUIElement DinoWorker helper bundle so headless workers never show a Dock icon.
    nonisolated static var workerExecutableURL: URL {
        let helperExec = appBundleURL.appendingPathComponent("Contents/Helpers/DinoWorker.app/Contents/MacOS/DinoWorker")
        if FileManager.default.isExecutableFile(atPath: helperExec.path) {
            return helperExec
        }
        let bundleExec = appBundleURL.appendingPathComponent("Contents/MacOS/Dino")
        if FileManager.default.fileExists(atPath: bundleExec.path) {
            return bundleExec
        }
        return Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    }

    nonisolated static func ensureDinoDirectory() {
        let dir = dinoDirectory
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: 0o700
        ])
        let wDir = workersDirectory
        try? FileManager.default.createDirectory(atPath: wDir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: 0o700
        ])
    }

    nonisolated static func workerDescriptorPath(for pid: pid_t) -> String {
        return "\(workersDirectory)/worker-\(pid).json"
    }

    nonisolated static func workerSocketPath(for pid: pid_t) -> String {
        return "\(workersDirectory)/worker-\(pid).sock"
    }

    /// Records an active headless worker descriptor to disk.
    static func recordWorker(pid: pid_t, port: UInt16, socketPath: String, profile: String) {
        ensureDinoDirectory()
        let desc = DinoWorkerDescriptor(
            pid: pid,
            port: port,
            socketPath: socketPath,
            profile: profile,
            createdAt: Date().timeIntervalSince1970
        )
        let path = workerDescriptorPath(for: pid)
        if let data = try? JSONEncoder().encode(desc) {
            FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    /// Scans and returns all actively running headless worker processes, purging stale records.
    nonisolated static func getRunningWorkers() -> [DinoWorkerDescriptor] {
        ensureDinoDirectory()
        let dir = workersDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            return []
        }
        var active: [DinoWorkerDescriptor] = []
        for file in files where file.hasSuffix(".json") && file.hasPrefix("worker-") {
            let fullPath = (dir as NSString).appendingPathComponent(file)
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: fullPath)),
                  let desc = try? JSONDecoder().decode(DinoWorkerDescriptor.self, from: data) else {
                unlink(fullPath)
                continue
            }
            let res = kill(desc.pid, 0)
            if res == 0 || errno == EPERM {
                active.append(desc)
            } else if errno == ESRCH {
                unlink(fullPath)
                unlink(desc.socketPath)
            } else {
                active.append(desc)
            }
        }
        return active.sorted(by: { $0.createdAt < $1.createdAt })
    }

    /// Returns the PID of the active Dino GUI browser if running.
    nonisolated static func getRunningGUIPID() -> pid_t? {
        let currentPid = getpid()
        for path in [guiPidFilePath] {
            guard let content = try? String(contentsOfFile: path, encoding: .utf8),
                  let pid = Int32(content.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                continue
            }
            if pid == currentPid {
                continue
            }
            if let app = NSRunningApplication(processIdentifier: pid) {
                let name = (app.localizedName ?? "").lowercased()
                let bundleId = (app.bundleIdentifier ?? "").lowercased()
                let isDino = name.contains("dino") || bundleId.contains("dino")
                let isRegularGUI = (app.activationPolicy == .regular)
                if isDino && isRegularGUI {
                    return pid
                } else {
                    unlink(path)
                }
            } else {
                unlink(path)
            }
        }
        return nil
    }

    /// Records the current process ID into ~/.dino/dino-gui.pid or worker registry.
    static func recordCurrentPID() {
        ensureDinoDirectory()
        let pid = getpid()
        let pidData = Data("\(pid)\n".utf8)
        if DinoHeadlessManager.isHeadless {
            if getRunningGUIPID() == nil {
                FileManager.default.createFile(atPath: legacyPidFilePath, contents: pidData, attributes: [.posixPermissions: 0o600])
            }
        } else {
            FileManager.default.createFile(atPath: guiPidFilePath, contents: pidData, attributes: [.posixPermissions: 0o600])
            FileManager.default.createFile(atPath: legacyPidFilePath, contents: pidData, attributes: [.posixPermissions: 0o600])
        }
    }

    /// Cleans up PID and socket files on process termination.
    static func cleanupOnExit() {
        let pid = getpid()
        if DinoHeadlessManager.isHeadless {
            let workerSock = workerSocketPath(for: pid)
            unlink(workerDescriptorPath(for: pid))
            unlink(workerSock)
            let defaultSock = "\(dinoDirectory)/dino.sock"
            var destBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
            let len = readlink(defaultSock, &destBuf, destBuf.count - 1)
            if len > 0 {
                destBuf[len] = 0
                if String(cString: destBuf) == workerSock {
                    DinoUnixSocketBridge.safeUnlinkSocket(defaultSock)
                }
            }
            if let legacyContent = try? String(contentsOfFile: legacyPidFilePath, encoding: .utf8),
               let legacyPid = Int32(legacyContent.trimmingCharacters(in: .whitespacesAndNewlines)),
               legacyPid == pid {
                unlink(legacyPidFilePath)
            }
        } else {
            if let guiContent = try? String(contentsOfFile: guiPidFilePath, encoding: .utf8),
               let guiPid = Int32(guiContent.trimmingCharacters(in: .whitespacesAndNewlines)),
               guiPid == pid {
                unlink(guiPidFilePath)
            }
            if let legacyContent = try? String(contentsOfFile: legacyPidFilePath, encoding: .utf8),
               let legacyPid = Int32(legacyContent.trimmingCharacters(in: .whitespacesAndNewlines)),
               legacyPid == pid {
                unlink(legacyPidFilePath)
            }
            DinoUnixSocketBridge.safeUnlinkSocket(DinoUnixSocketBridge.defaultSocketPath)
        }
    }

    /// Returns any running Dino PID (GUI or worker) if alive.
    static func getRunningPID() -> pid_t? {
        if let gui = getRunningGUIPID() {
            return gui
        }
        let workers = getRunningWorkers()
        if let first = workers.first {
            return first.pid
        }
        let path = legacyPidFilePath
        guard let content = try? String(contentsOfFile: path, encoding: .utf8),
              let pid = Int32(content.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        let res = kill(pid, 0)
        if res == 0 || errno == EPERM {
            return pid
        } else if errno == ESRCH {
            unlink(path)
            return nil
        } else {
            return pid
        }
    }

    /// Resolves the intended endpoint (worker vs GUI) for CLI driver commands.
    static func resolveTargetEndpoint(
        explicitPort: UInt16? = nil,
        explicitSocket: String? = nil,
        preferGUI: Bool = false,
        preferWorker: Bool = false
    ) -> TargetEndpoint {
        if let s = explicitSocket {
            let matchingWorker = getRunningWorkers().first(where: { $0.socketPath == s })
            let p = explicitPort ?? matchingWorker?.port ?? (s.contains("worker-") ? 9223 : DinoAgentServer.defaultPort)
            return TargetEndpoint(socketPath: s, port: p, targetType: "custom")
        }
        if let p = explicitPort {
            let matchingWorker = getRunningWorkers().first(where: { $0.port == p })
            return TargetEndpoint(socketPath: matchingWorker?.socketPath, port: p, targetType: "custom")
        }

        let guiPID = getRunningGUIPID()
        let workers = getRunningWorkers()

        if preferGUI {
            return TargetEndpoint(
                socketPath: guiPID != nil ? DinoUnixSocketBridge.defaultSocketPath : nil,
                port: DinoAgentServer.defaultPort,
                targetType: "gui"
            )
        }

        if preferWorker {
            if let lastWorker = workers.last {
                return TargetEndpoint(
                    socketPath: lastWorker.socketPath,
                    port: lastWorker.port,
                    targetType: "worker"
                )
            }
            return TargetEndpoint(socketPath: nil, port: 0, targetType: "worker")
        }

        // Default heuristic: If an isolated headless worker is active, route automation commands to worker!
        if let lastWorker = workers.last {
            return TargetEndpoint(
                socketPath: lastWorker.socketPath,
                port: lastWorker.port,
                targetType: "worker"
            )
        }

        // If no worker is active, route to the GUI browser
        if guiPID != nil {
            return TargetEndpoint(
                socketPath: DinoUnixSocketBridge.defaultSocketPath,
                port: DinoAgentServer.defaultPort,
                targetType: "gui"
            )
        }

        // Fallback default
        return TargetEndpoint(
            socketPath: DinoUnixSocketBridge.defaultSocketPath,
            port: DinoAgentServer.defaultPort,
            targetType: "default"
        )
    }


    @discardableResult
    nonisolated static func spawnWorker(
        port: UInt16? = nil,
        socket: String? = nil,
        profile: String? = nil,
        proxy: String? = nil,
        idleTimeout: Double? = nil,
        noReap: Bool = false
    ) -> DinoWorkerDescriptor? {
        ensureDinoDirectory()
        let selectedProfile = profile ?? "agent"
        let proc = Process()
        proc.executableURL = workerExecutableURL

        var childArgs = ["headless", "--daemon-child", "--profile", selectedProfile]
        if let p = port {
            childArgs.append(contentsOf: ["--port", "\(p)"])
        }
        if let s = socket {
            childArgs.append(contentsOf: ["--socket", s])
        }
        if let prx = proxy {
            childArgs.append(contentsOf: ["--proxy", prx])
        }
        if noReap {
            childArgs.append("--no-reap")
        } else if let timeout = idleTimeout {
            childArgs.append(contentsOf: ["--idle-timeout", "\(timeout)"])
        }

        proc.arguments = childArgs
        proc.standardInput = FileHandle.nullDevice

        var env = ProcessInfo.processInfo.environment
        env["DINO_HEADLESS"] = "1"
        proc.environment = env

        let logPath = logFilePath
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        if let logHandle = FileHandle(forWritingAtPath: logPath) {
            logHandle.seekToEndOfFile()
            proc.standardOutput = logHandle
            proc.standardError = logHandle
        } else {
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
        }

        do {
            try proc.run()
            let childPid = proc.processIdentifier

            // Poll up to 6.0s for child worker to register its descriptor and accept /health requests
            var workerDesc: DinoWorkerDescriptor? = nil
            let deadline = Date().addingTimeInterval(6.0)
            while Date() < deadline {
                if kill(childPid, 0) != 0 { break }
                let workers = getRunningWorkers()
                if let found = workers.first(where: { $0.pid == childPid }) {
                    let sockHealthy = FileManager.default.fileExists(atPath: found.socketPath) &&
                        (DinoCLIClient.sendUnixSocketRequest(method: "GET", path: "/health", body: nil, socketPath: found.socketPath, timeoutSeconds: 1)?.statusCode == 200)
                    let httpHealthy = !sockHealthy &&
                        (DinoCLIClient.sendHTTPRequest(method: "GET", path: "/health", body: nil, port: found.port, timeoutSeconds: 1)?.statusCode == 200)
                    if sockHealthy || httpHealthy {
                        workerDesc = found
                        break
                    }
                }
                Thread.sleep(forTimeInterval: 0.05)
            }

            if kill(childPid, 0) == 0 {
                return workerDesc ?? DinoWorkerDescriptor(
                    pid: childPid,
                    port: port ?? (getRunningGUIPID() != nil ? 9223 : DinoAgentServer.defaultPort),
                    socketPath: socket ?? workerSocketPath(for: childPid),
                    profile: selectedProfile,
                    createdAt: Date().timeIntervalSince1970
                )
            }
            return nil
        } catch {
            return nil
        }
    }

    static func handleStart(
        port: UInt16?,
        socket: String?,
        profile: String?,
        proxy: String? = nil,
        idleTimeout: Double?,
        noReap: Bool
    ) {
        ensureDinoDirectory()
        let guiPid = getRunningGUIPID()
        let selectedProfile = profile ?? "agent"

        if let gui = guiPid {
            print("[dino] GUI instance detected (PID \(gui)). Spawning isolated headless agent worker...")
        }

        guard let workerDesc = spawnWorker(
            port: port,
            socket: socket,
            profile: profile,
            proxy: proxy,
            idleTimeout: idleTimeout,
            noReap: noReap
        ) else {
            emitError("[dino] Failed to start headless worker. Check \(logFilePath) for details.")
            exit(1)
        }

        print("[dino] Headless worker started (PID \(workerDesc.pid), Profile: \(selectedProfile))")
        print("[dino] HTTP: http://127.0.0.1:\(workerDesc.port)")
        print("[dino] Socket: \(workerDesc.socketPath)")
        if noReap || (idleTimeout == nil && selectedProfile == "agent") {
            print("[dino] Auto-reaper: disabled")
        } else {
            let to = idleTimeout ?? 60.0
            print("[dino] Auto-reaper: active (\(Int(to))s idle timeout)")
        }
        exit(0)
    }

    static func handleStop(stopAll: Bool = false, stopWorkersOnly: Bool = false, stopGUIOnly: Bool = false) {
        let guiPid = getRunningGUIPID()
        let workers = getRunningWorkers()

        if stopGUIOnly {
            if let gui = guiPid {
                terminateProcess(gui)
                unlink(guiPidFilePath)
                unlink(DinoUnixSocketBridge.defaultSocketPath)
                print("[dino] Dino GUI (PID \(gui)) stopped")
            } else {
                print("[dino] Dino GUI is not running")
            }
            exit(0)
        }

        if stopWorkersOnly {
            if workers.isEmpty {
                print("[dino] No headless workers running")
            } else {
                for w in workers {
                    terminateProcess(w.pid)
                    unlink(workerDescriptorPath(for: w.pid))
                    unlink(w.socketPath)
                }
                if let gui = guiPid {
                    print("[dino] Stopped \(workers.count) headless worker(s). GUI browser remains active (PID \(gui)).")
                } else {
                    print("[dino] Stopped \(workers.count) headless worker(s)")
                }
            }
            exit(0)
        }

        if stopAll {
            var stoppedCount = 0
            for w in workers {
                terminateProcess(w.pid)
                unlink(workerDescriptorPath(for: w.pid))
                unlink(w.socketPath)
                stoppedCount += 1
            }
            if let gui = guiPid {
                terminateProcess(gui)
                unlink(guiPidFilePath)
                unlink(DinoUnixSocketBridge.defaultSocketPath)
                stoppedCount += 1
                print("[dino] Stopped all Dino instances (GUI + \(workers.count) worker(s))")
            } else if stoppedCount > 0 {
                print("[dino] Stopped \(stoppedCount) headless worker(s)")
            } else {
                print("[dino] No running Dino instances found")
            }
            unlink(legacyPidFilePath)
            exit(0)
        }

        // Default 'dino stop':
        // If workers are running, stop workers cleanly!
        if !workers.isEmpty {
            for w in workers {
                terminateProcess(w.pid)
                unlink(workerDescriptorPath(for: w.pid))
                unlink(w.socketPath)
            }
            if let gui = guiPid {
                print("[dino] Stopped \(workers.count) headless worker(s). Dino GUI (PID \(gui)) is still active. Use 'dino stop --all' to quit GUI.")
            } else {
                unlink(legacyPidFilePath)
                print("[dino] Stopped \(workers.count) headless worker(s)")
            }
            exit(0)
        }

        // No workers running, but GUI is running
        if let gui = guiPid {
            print("[dino] No headless workers are running. Dino GUI is running (PID \(gui)). Run 'dino stop --gui' or 'dino stop --all' to quit GUI.")
            exit(0)
        }

        unlink(legacyPidFilePath)
        unlink(DinoUnixSocketBridge.defaultSocketPath)
        print("[dino] No running Dino instances found")
        exit(0)
    }

    static func terminateProcess(_ pid: pid_t) {
        kill(pid, SIGTERM)
        for _ in 0..<20 {
            usleep(50_000)
            if kill(pid, 0) != 0 { return }
        }
        kill(pid, SIGKILL)
        usleep(50_000)
    }

    static func handleStatus(port: UInt16?) {
        let guiPid = getRunningGUIPID()
        let workers = getRunningWorkers()

        if guiPid == nil && workers.isEmpty {
            print("Dino: stopped")
            exit(0)
        }

        if let gui = guiPid {
            print("Dino GUI: running (PID \(gui))")
            print("  HTTP: http://127.0.0.1:9222")
            print("  IPC Socket: \(DinoUnixSocketBridge.defaultSocketPath)")
        } else {
            print("Dino GUI: stopped")
        }

        if workers.isEmpty {
            print("Headless Workers: 0 active")
        } else {
            print("Headless Workers (\(workers.count) active):")
            for w in workers {
                let age = Int(Date().timeIntervalSince1970 - w.createdAt)
                print("  - Worker \(w.pid): running (Port \(w.port), Profile: \(w.profile), Socket: \(w.socketPath), Uptime: \(age)s)")
            }
        }
        exit(0)
    }

    static func handleHeadless(
        isDaemonChild: Bool,
        profile: String?,
        proxy: String? = nil,
        idleTimeout: Double?,
        noReap: Bool
    ) -> Bool {
        DinoHeadlessManager.isHeadless = true
        NSApplication.shared.setActivationPolicy(.accessory)

        if let prx = proxy {
            DinoHeadlessManager.shared.proxyURLString = prx
        }

        if let profName = profile, let p = DinoProfileType(rawValue: profName) {
            DinoHeadlessManager.shared.profile = p
        } else {
            DinoHeadlessManager.shared.profile = .agent
        }

        if noReap {
            DinoHeadlessManager.shared.autoReapEnabled = false
        } else if let timeout = idleTimeout {
            DinoHeadlessManager.shared.idleTimeoutSeconds = timeout
        }

        if !isDaemonChild {
            if let guiPid = getRunningGUIPID() {
                print("[dino] GUI instance detected (PID \(guiPid)). Running as concurrent headless worker.")
            }
        }

        recordCurrentPID()
        setupSignalHandlers()
        return false
    }

    // MARK: - Signal Handling

    static func setupSignalHandlers() {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler {
            print("\n[dino] Headless runtime stopped")
            cleanupOnExit()
            exit(0)
        }
        intSource.resume()
        sigintSource = intSource

        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            cleanupOnExit()
            exit(0)
        }
        termSource.resume()
        sigtermSource = termSource
    }

    // MARK: - HTTP Status Probe

    struct StatusProbeResult {
        let mode: String
        let tabCount: Int
        let port: Int
        let socketPath: String
    }

    static func probeStatus(port: UInt16) -> StatusProbeResult? {
        let sock = DinoUnixSocketBridge.defaultSocketPath
        if FileManager.default.fileExists(atPath: sock),
           let resp = DinoCLIClient.sendUnixSocketRequest(method: "GET", path: "/status", body: nil, socketPath: sock, timeoutSeconds: 1),
           resp.statusCode == 200, let json = resp.jsonObject {
            let mode = (json["mode"] as? String) ?? "daemon"
            let tabCount = (json["tabCount"] as? Int) ?? (json["tabsCount"] as? Int) ?? 0
            let p = (json["port"] as? Int) ?? Int(port)
            let unixSocket = json["unixSocket"] as? [String: Any]
            let socketPath = (unixSocket?["path"] as? String) ?? sock
            return StatusProbeResult(mode: mode, tabCount: tabCount, port: p, socketPath: socketPath)
        }

        guard let url = URL(string: "http://127.0.0.1:\(port)/status") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 0.6
        let token = DinoAgentServer.loadOrCreateAgentToken()
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var result: StatusProbeResult? = nil

        let task = URLSession.shared.dataTask(with: request) { data, _, _ in
            defer { semaphore.signal() }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            let mode = (json["mode"] as? String) ?? "daemon"
            let tabCount = (json["tabCount"] as? Int) ?? (json["tabsCount"] as? Int) ?? 0
            let port = (json["port"] as? Int) ?? Int(port)
            let unixSocket = json["unixSocket"] as? [String: Any]
            let socketPath = (unixSocket?["path"] as? String) ?? DinoUnixSocketBridge.defaultSocketPath
            result = StatusProbeResult(mode: mode, tabCount: tabCount, port: port, socketPath: socketPath)
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 0.7)
        return result
    }
}
