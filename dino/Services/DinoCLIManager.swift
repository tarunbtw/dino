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

    static var sigintSource: DispatchSourceSignal?
    static var sigtermSource: DispatchSourceSignal?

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


    // MARK: - Main Dispatcher

    /// Inspects CommandLine arguments and executes CLI subcommands.
    /// Returns false if execution should proceed to regular AppKit / SwiftUI lifecycle (GUI or headless).
    @MainActor
    static func run() -> Bool {
        if DinoApp.isUITesting || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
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

}
