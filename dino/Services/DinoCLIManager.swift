//
//  DinoCLIManager.swift
//  dino
//
//  Created by tarun on 27/10/26.
//

import Foundation
import AppKit

/// Central CLI dispatcher and process lifecycle manager for Dino.
/// Implements concurrent multi-instance orchestration, isolated agent profiles,
/// auto-reaping idle governance, and conflict-free daemon execution.
enum DinoCLIManager {

    private static var sigintSource: DispatchSourceSignal?
    private static var sigtermSource: DispatchSourceSignal?

    nonisolated struct DinoWorkerDescriptor: Codable, Sendable {
        let pid: Int32
        let port: UInt16
        let socketPath: String
        let profile: String
        let createdAt: Double
    }

    struct TargetEndpoint {
        let socketPath: String?
        let port: UInt16
        let targetType: String
    }

    nonisolated static var dinoDirectory: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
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

    /// Resolves the canonical .app bundle URL regardless of symlink execution paths.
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
            try? data.write(to: URL(fileURLWithPath: path))
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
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
        if DinoHeadlessManager.isHeadless {
            if getRunningGUIPID() == nil {
                try? "\(pid)\n".write(toFile: legacyPidFilePath, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: legacyPidFilePath)
            }
        } else {
            try? "\(pid)\n".write(toFile: guiPidFilePath, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: guiPidFilePath)
            try? "\(pid)\n".write(toFile: legacyPidFilePath, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: legacyPidFilePath)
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
            let p = explicitPort ?? (s.contains("worker-") ? 9223 : DinoAgentServer.defaultPort)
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
                socketPath: DinoUnixSocketBridge.defaultSocketPath,
                port: DinoAgentServer.defaultPort,
                targetType: "gui"
            )
        }

        if preferWorker, let lastWorker = workers.last {
            return TargetEndpoint(
                socketPath: lastWorker.socketPath,
                port: lastWorker.port,
                targetType: "worker"
            )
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

    /// Emits an error message to stderr.
    static func emitError(_ message: String) {
        let formatted = "\(message)\n"
        if let data = formatted.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }

    // MARK: - Main Dispatcher

    /// Inspects CommandLine arguments and executes CLI subcommands.
    /// Returns false if execution should proceed to regular AppKit / SwiftUI lifecycle (GUI or headless).
    @MainActor
    static func run() -> Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return false
        }

        setlinebuf(stdout)
        setlinebuf(stderr)

        // Strip macOS LaunchServices / AppKit system arguments (e.g. -psn_..., -NSTreatUnknownArgumentsAsOpen YES)
        let allArgs = Array(CommandLine.arguments.dropFirst())
        var rawArgs: [String] = []
        var argIdx = 0
        while argIdx < allArgs.count {
            let arg = allArgs[argIdx]
            if arg.lowercased().hasPrefix("-psn_") {
                argIdx += 1
                continue
            }
            if arg.hasPrefix("-NS") || arg.hasPrefix("-Apple") {
                argIdx += (argIdx + 1 < allArgs.count && !allArgs[argIdx + 1].hasPrefix("-")) ? 2 : 1
                continue
            }
            rawArgs.append(arg)
            argIdx += 1
        }

        // 1. No arguments: launch native GUI browser (or activate existing GUI instance)
        if rawArgs.isEmpty {
            if let pid = getRunningGUIPID(), let app = NSRunningApplication(processIdentifier: pid) {
                if #available(macOS 14.0, *) {
                    app.activate()
                } else {
                    app.activate(options: [.activateIgnoringOtherApps])
                }
                print("[dino] Dino GUI is already running (PID \(pid)). Brought window to front.")
                return true
            }
            return false
        }

        // 2. Intercept browser automation driver subcommands (snap, click, type, etc.)
        // Strip leading/interspersed daemon wrapper options (--profile, --proxy, --idle-timeout, --no-reap, --headless)
        // and forward explicit --port / --socket cleanly so subcommands never fail unknown-option validation.
        let driverCommands = DinoCLIClient.driverCommandNames

        var wrapperPort: UInt16? = nil
        var wrapperSocket: String? = nil
        var strippedArgs: [String] = []
        var foundDriverCmdIndex: Int? = nil

        var scanIdx = 0
        while scanIdx < rawArgs.count {
            let tok = rawArgs[scanIdx]

            if foundDriverCmdIndex == nil && driverCommands.contains(tok.lowercased()) && !tok.hasPrefix("-") {
                foundDriverCmdIndex = strippedArgs.count
                strippedArgs.append(tok)
                scanIdx += 1
                continue
            }

            if tok == "--headless" || tok == "--no-reap" {
                scanIdx += 1
                continue
            }
            if tok.hasPrefix("--profile=") || tok.hasPrefix("--proxy=") || tok.hasPrefix("--idle-timeout=") {
                if tok.hasPrefix("--proxy=") {
                    setenv("DINO_PROXY", String(tok.dropFirst(8)), 1)
                }
                scanIdx += 1
                continue
            }
            if tok == "--profile" || tok == "--proxy" || tok == "--idle-timeout" {
                if tok == "--proxy", scanIdx + 1 < rawArgs.count {
                    setenv("DINO_PROXY", rawArgs[scanIdx + 1], 1)
                }
                scanIdx += (scanIdx + 1 < rawArgs.count ? 2 : 1)
                continue
            }
            if tok == "--port", scanIdx + 1 < rawArgs.count, let p = UInt16(rawArgs[scanIdx + 1]) {
                wrapperPort = p
                strippedArgs.append(contentsOf: [tok, rawArgs[scanIdx + 1]])
                scanIdx += 2
                continue
            }
            if tok.hasPrefix("--port="), let p = UInt16(String(tok.dropFirst(7))) {
                wrapperPort = p
                strippedArgs.append(tok)
                scanIdx += 1
                continue
            }
            if tok == "--socket", scanIdx + 1 < rawArgs.count {
                wrapperSocket = rawArgs[scanIdx + 1]
                strippedArgs.append(contentsOf: [tok, rawArgs[scanIdx + 1]])
                scanIdx += 2
                continue
            }
            if tok.hasPrefix("--socket=") {
                wrapperSocket = String(tok.dropFirst(9))
                strippedArgs.append(tok)
                scanIdx += 1
                continue
            }

            strippedArgs.append(tok)
            scanIdx += 1
        }

        if let cmdIdx = foundDriverCmdIndex {
            let cmd = strippedArgs[cmdIdx].lowercased()
            var cmdArgs = strippedArgs
            cmdArgs.remove(at: cmdIdx)
            return DinoCLIClient.execute(command: cmd, rawArgs: cmdArgs, port: wrapperPort, socketPath: wrapperSocket)
        }

        // 4. Parse daemon options and process lifecycle subcommand tokens
        var subcommand: String? = nil
        var mcpAction: String? = nil
        var mcpTarget: String? = nil
        var configuredPort: UInt16? = nil
        var configuredSocket: String? = nil
        var configuredProfile: String? = nil
        var configuredProxy: String? = nil
        var configuredIdleTimeout: Double? = nil
        var noReap = false
        var stopWorkersOnly = false
        var stopGUIOnly = false
        var stopAll = false
        var isDaemonChild = false
        var unrecognizedTokens: [String] = []

        var i = 0
        while i < rawArgs.count {
            let token = rawArgs[i]

            switch token {
            case "version", "--version", "-v":
                if subcommand == nil {
                    subcommand = "version"
                } else {
                    unrecognizedTokens.append(token)
                }

            case "help", "--help", "-h":
                if let sub = subcommand {
                    DinoCLIClient.showCommandHelp(sub.lowercased())
                    exit(0)
                } else {
                    subcommand = "help"
                }

            case "start", "daemon":
                if subcommand == nil {
                    subcommand = "start"
                } else {
                    unrecognizedTokens.append(token)
                }

            case "stop":
                if subcommand == nil {
                    subcommand = "stop"
                } else {
                    unrecognizedTokens.append(token)
                }

            case "status":
                if subcommand == nil {
                    subcommand = "status"
                } else {
                    unrecognizedTokens.append(token)
                }

            case "headless", "--headless":
                if subcommand == nil {
                    subcommand = "headless"
                } else {
                    unrecognizedTokens.append(token)
                }

            case "mcp", "--mcp":
                if subcommand == nil {
                    subcommand = "mcp"
                    if i + 1 < rawArgs.count {
                        let next = rawArgs[i + 1].lowercased()
                        if next == "install" || next == "config" {
                            i += 1
                            mcpAction = next
                            if i + 1 < rawArgs.count && !rawArgs[i + 1].hasPrefix("-") {
                                i += 1
                                mcpTarget = rawArgs[i]
                            }
                        }
                    }
                } else {
                    unrecognizedTokens.append(token)
                }

            case "--claude":
                mcpTarget = "claude"

            case "--cursor":
                mcpTarget = "cursor"

            case "--windsurf":
                mcpTarget = "windsurf"

            case "--daemon-child":
                isDaemonChild = true

            case "--profile":
                i += 1
                if i < rawArgs.count {
                    configuredProfile = rawArgs[i]
                } else {
                    emitError("dino: option '--profile' requires an argument (agent, ephemeral, user)")
                    exit(1)
                }

            case "--idle-timeout":
                i += 1
                if i < rawArgs.count, let sec = Double(rawArgs[i]) {
                    configuredIdleTimeout = sec
                } else {
                    emitError("dino: option '--idle-timeout' requires a number in seconds")
                    exit(1)
                }

            case "--proxy":
                i += 1
                if i < rawArgs.count {
                    configuredProxy = rawArgs[i]
                    setenv("DINO_PROXY", rawArgs[i], 1)
                } else {
                    emitError("dino: option '--proxy' requires a proxy URL (e.g. http://127.0.0.1:8080 or socks5://127.0.0.1:1080)")
                    exit(1)
                }

            case "--no-reap":
                noReap = true

            case "--workers":
                stopWorkersOnly = true

            case "--all":
                stopAll = true

            case "--gui":
                stopGUIOnly = true

            case "--port":
                i += 1
                if i < rawArgs.count, let p = UInt16(rawArgs[i]) {
                    configuredPort = p
                    setenv("DINO_AGENT_PORT", rawArgs[i], 1)
                } else {
                    emitError("dino: option '--port' requires a valid port number")
                    emitError("Run 'dino help' for usage.")
                    exit(1)
                }

            case "--socket":
                i += 1
                if i < rawArgs.count {
                    let s = rawArgs[i]
                    configuredSocket = s
                    DinoUnixSocketBridge.configuredSocketPath = s
                    setenv("DINO_SOCKET_PATH", s, 1)
                } else {
                    emitError("dino: option '--socket' requires a socket path")
                    emitError("Run 'dino help' for usage.")
                    exit(1)
                }

            default:
                if token.hasPrefix("--port=") {
                    let val = String(token.dropFirst(7))
                    if let p = UInt16(val) {
                        configuredPort = p
                        setenv("DINO_AGENT_PORT", val, 1)
                    } else {
                        emitError("dino: option '--port' requires a valid port number")
                        emitError("Run 'dino help' for usage.")
                        exit(1)
                    }
                } else if token.hasPrefix("--socket=") {
                    let val = String(token.dropFirst(9))
                    configuredSocket = val
                    DinoUnixSocketBridge.configuredSocketPath = val
                    setenv("DINO_SOCKET_PATH", val, 1)
                } else if token.hasPrefix("--profile=") {
                    configuredProfile = String(token.dropFirst(10))
                } else if token.hasPrefix("--proxy=") {
                    let val = String(token.dropFirst(8))
                    configuredProxy = val
                    setenv("DINO_PROXY", val, 1)
                } else if token.hasPrefix("--idle-timeout=") {
                    if let sec = Double(token.dropFirst(15)) {
                        configuredIdleTimeout = sec
                    } else {
                        emitError("dino: option '--idle-timeout' requires a number in seconds")
                        exit(1)
                    }
                } else {
                    unrecognizedTokens.append(token)
                }
            }

            i += 1
        }

        // 4. Reject unrecognized tokens strictly (unless help <driver_command>)
        if let firstUnrecognized = unrecognizedTokens.first {
            if subcommand == "help" {
                DinoCLIClient.showCommandHelp(firstUnrecognized.lowercased())
                exit(0)
            }
            if firstUnrecognized.hasPrefix("-") {
                emitError("dino: unknown option '\(firstUnrecognized)'")
            } else {
                emitError("dino: unknown command '\(firstUnrecognized)'")
            }
            emitError("Run 'dino help' for usage.")
            exit(1)
        }

        guard let cmd = subcommand else {
            return false
        }

        // 5. Dispatch subcommands
        switch cmd {
        case "version":
            handleVersion()
            return true

        case "help":
            handleHelp()
            return true

        case "start":
            handleStart(
                port: configuredPort,
                socket: configuredSocket,
                profile: configuredProfile,
                proxy: configuredProxy,
                idleTimeout: configuredIdleTimeout,
                noReap: noReap
            )
            return true

        case "stop":
            handleStop(stopAll: stopAll, stopWorkersOnly: stopWorkersOnly, stopGUIOnly: stopGUIOnly)
            return true

        case "status":
            handleStatus(port: configuredPort)
            return true

        case "mcp":
            if mcpAction == "install" {
                DinoMCPServer.install(target: mcpTarget)
                exit(0)
            } else if mcpAction == "config" {
                DinoMCPServer.printConfig()
                exit(0)
            } else {
                DinoMCPServer.run()
                exit(0)
            }

        case "headless":
            return handleHeadless(
                isDaemonChild: isDaemonChild,
                profile: configuredProfile,
                proxy: configuredProxy,
                idleTimeout: configuredIdleTimeout,
                noReap: noReap
            )

        default:
            emitError("dino: unknown command '\(cmd)'")
            emitError("Run 'dino help' for usage.")
            exit(1)
        }
    }

    // MARK: - Subcommand Implementations

    private static func handleVersion() {
        let version = DinoVersion.currentVersion
        let build = DinoVersion.currentBuild
        print("dino version \(version) (build \(build))")
        exit(0)
    }

    private static func handleHelp() {
        let helpText = """
        Dino - Native macOS browser engine and agent runtime

        Usage:
          dino [command] [options]

        Daemon & Process Commands:
          start               Run as a background daemon in RAM (supports concurrent workers)
          stop                Stop running workers or instances (--workers, --gui, --all)
          status              Check running GUI and worker status
          headless            Run in foreground with live console logs
          mcp                 Run stdio Model Context Protocol (MCP) server
          mcp install         Auto-register MCP server in Claude Desktop, Cursor, Windsurf
          mcp config          Print JSON snippet for MCP server registration
          version             Print version information
          help                Show available commands and options

        Daemon & Worker Options:
          --profile <type>    Browser profile partition: agent (default), ephemeral, user
          --idle-timeout <s>  Worker auto-reap idle countdown in seconds (default: 60)
          --no-reap           Disable auto-reaping idle shutdown
          --port <port>       Explicit loopback HTTP port (default: auto-allocated)
          --socket <path>     Explicit Unix domain socket path
          --workers           Target all headless workers (for stop)
          --gui               Target GUI instance (for stop/snap/commands)
          --all               Target all Dino instances (for stop)

        Browser Automation Commands (Token-Optimized Driver):
          snap [options]      Capture compact semantic markdown snapshot
          diff [options]      Read DOM mutations since last turn (~26 tokens)
          find [options]      Fast element lookup returning target ref (~15 tokens)
          open, goto <url>    Navigate active tab to URL
          click <ref>         Click element by reference (e.g. e5)
          dblclick <ref>      Double-click element by reference (or click --double)
          type <ref> <text>   Type text into input field (e.g. e2)
          press <key>         Dispatch key chord (e.g. Enter, Meta+A)
          drag <from> <to>    Drag source element to destination element
          hover <ref>         Hover over element
          select <ref> <val>  Select dropdown option by value or text
          scroll [dir] [px]   Scroll active page (default: down 300)
          wait [ms]           Wait for page stability, selector, text, or state
          dialog [action]     Inspect, accept, dismiss, or configure dialog handling
          ext [subcommand]    Inspect and manage installed WebExtensions
          tabs                List open tabs in clean tabular format
          tab new [url]       Open a new tab
          tab switch <id|idx> Switch active tab by index (1-based) or ID
          tab close [id|idx]  Close tab by index or ID (default: active)
          eval <script>       Evaluate JavaScript and print result
          shot [file]         Capture screenshot (saves PNG or '-' for stdout)
          upload <ref> <file> Stage and upload files to file input
          storage [op]        Inspect, set, or clear web storage & storageState
          console [level]     Inspect console entries (log, warn, error)
          network [filter]    Inspect HTTP/XHR network requests
          downloads [subcmd]  List or wait for active file downloads
          back, forward       Navigate history backward or forward
          reload              Reload the current page
          token [options]     Display agent authentication token (--header, --json)
          playbook <subcmd>   Record or replay macro playbooks (record, stop, run, list, export, rm, --var)
          route <subcmd>      Intercept, block, or mock network requests (block, mock, list, clear)
          hitl [subcmd]       Check or resolve Human-in-the-Loop challenges (status, resolve)

        Driver Options:
          --gui               Route action specifically to GUI window
          --worker            Route action specifically to headless worker
          --native            Dispatch native hardware events via macOS CGEvent
          --right, -r         Trigger context menu / right-click (for click)
          --submit            Press Enter after typing (for type)
          --clear             Clear input field before typing (for type)
          --json, -j          Output raw JSON AST (for snap)
          -v, --viewport      Capture viewport elements only (for snap/find)
          -t, --target <ref>  Target subtree or element ID (for snap)
          -r, --role <role>   Filter elements by ARIA role (for snap/find)
          --text <query>      Filter by text (for snap/find/wait)
          --state <state>     Filter by state (for wait: visible, enabled, checked)
          --mode <mode>       Wait mode: auto, selector, text, state, networkidle
          --tab <id|idx>      Target specific tab by index or ID
          -l, --labeled       Render element ID badges on screenshot (for shot)
          --crop              Auto-crop to active container/modal (for shot)
        """
        print(helpText)
        exit(0)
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
        let bundleExec = appBundleURL.appendingPathComponent("Contents/MacOS/Dino")
        let execURL = FileManager.default.fileExists(atPath: bundleExec.path)
            ? bundleExec
            : (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
        let proc = Process()
        proc.executableURL = execURL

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

            // Poll up to 1.5s for child worker to register its descriptor and create its IPC socket
            var workerDesc: DinoWorkerDescriptor? = nil
            let deadline = Date().addingTimeInterval(1.5)
            while Date() < deadline {
                if kill(childPid, 0) != 0 { break }
                let workers = getRunningWorkers()
                if let found = workers.first(where: { $0.pid == childPid }),
                   FileManager.default.fileExists(atPath: found.socketPath) {
                    workerDesc = found
                    break
                }
                Thread.sleep(forTimeInterval: 0.03)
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

    private static func handleStart(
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

    private static func handleStop(stopAll: Bool = false, stopWorkersOnly: Bool = false, stopGUIOnly: Bool = false) {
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
                print("[dino] Stopped \(workers.count) headless worker(s). GUI browser remains active.")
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

    private static func terminateProcess(_ pid: pid_t) {
        kill(pid, SIGTERM)
        for _ in 0..<20 {
            usleep(50_000)
            if kill(pid, 0) != 0 { return }
        }
        kill(pid, SIGKILL)
        usleep(50_000)
    }

    private static func handleStatus(port: UInt16?) {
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

    private static func handleHeadless(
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

    private static func setupSignalHandlers() {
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
        let token = ProcessInfo.processInfo.environment["DINO_TOKEN"]
            ?? ProcessInfo.processInfo.environment["DINO_TOKEN"]
            ?? (try? String(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dino/agent-token"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (try? String(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dino/agent-token"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let t = token, !t.isEmpty {
            request.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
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

