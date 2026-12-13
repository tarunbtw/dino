//
//  DinoCLIClient.swift
//  dino
//
//  Created by tarun on 28/10/26.
//

import Foundation
import Darwin

/// First-class CLI automation client for driving Dino from the terminal with maximum token efficiency.
/// Connects via local POSIX Unix domain socket (`~/.dino/dino.sock`) with automatic loopback HTTP fallback.
enum DinoCLIClient {

    struct CLIExitError: Error {
        let code: Int32
    }

    // MARK: - HTTP Response Model

    struct HTTPResponse: Sendable {
        let statusCode: Int
        let headers: [String: String]
        let body: Data

        nonisolated var bodyString: String {
            String(data: body, encoding: .utf8) ?? ""
        }

        nonisolated var jsonObject: [String: Any]? {
            (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        }
    }

    // MARK: - Standard Unix I/O Helpers

    nonisolated(unsafe) static var outputSink: ((_ message: String, _ isError: Bool) -> Void)?

    static func writePOSIX(fd: Int32, text: String) {
        let utf8 = Array(text.utf8)
        var offset = 0
        while offset < utf8.count {
            let written = utf8.withUnsafeBufferPointer { buf in
                Darwin.write(fd, buf.baseAddress! + offset, utf8.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else {
                // EPIPE or closed descriptor: stop quietly without throwing Obj-C NSFileHandle exceptions.
                return
            }
        }
    }

    static func emitError(_ message: String) {
        if let sink = outputSink {
            sink(message, true)
            return
        }
        writePOSIX(fd: STDERR_FILENO, text: "\(message)\n")
    }

    static func emitOutput(_ message: String) {
        if let sink = outputSink {
            sink(message, false)
            return
        }
        writePOSIX(fd: STDOUT_FILENO, text: "\(message)\n")
    }

    // MARK: - Argument Parsing

    struct ParsedArgs {
        var positionals: [String] = []
        var flags: Set<String> = []
        var options: [String: String] = [:]
        var multiOptions: [String: [String]] = [:]

        func stringOption(_ keys: [String]) -> String? {
            for k in keys {
                if let val = options[k] { return val }
            }
            return nil
        }

        func boolFlag(_ keys: [String]) -> Bool {
            for k in keys {
                if flags.contains(k) { return true }
                if let opt = options[k], opt == "true" || opt == "1" { return true }
            }
            return false
        }
    }

    struct CLICommandSpec {
        let allowedOptions: Set<String>
        let valueOptions: Set<String>
    }

    private static let globalOptions: Set<String> = ["--port", "--socket", "--gui", "--worker", "--help", "-h"]
    private static let baseValueOptions: Set<String> = ["--tab", "--port", "--socket"]

    static let commandSpecs: [String: CLICommandSpec] = {
        func spec(_ allowed: Set<String>, values: Set<String> = []) -> CLICommandSpec {
            CLICommandSpec(allowedOptions: allowed, valueOptions: values.union(baseValueOptions))
        }

        let snap = spec(["--json", "-j", "--all", "--viewport", "-v", "--viewportOnly", "--target", "-t", "--role", "-r", "--text", "--depth", "--limit", "--offset", "--track", "--unrestricted", "--force", "-u", "--tab", "--labeled", "-l", "--coords"],
                        values: ["--target", "-t", "--role", "-r", "--text", "--depth", "--limit", "--offset"])
        let diff = spec(["--json", "-j", "--viewport", "-v", "--tab"])
        let open = spec(["--allow-local-files", "--local", "-l", "--wait", "-w", "--tab", "--snap", "-s", "--all", "-v", "--viewport"],
                        values: ["--wait", "-w"])
        let nav = spec(["--wait", "-w", "--tab"], values: ["--wait", "-w"])
        let click = spec(["--native", "--force", "--right", "-r", "--double", "-d", "--wait", "-w", "--tab", "--coords", "-c", "--offset", "--offset-coords", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y", "--context-menu"],
                         values: ["--wait", "-w", "--coords", "-c", "--offset", "--offset-coords", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"])
        let dblclick = spec(["--native", "--force", "--wait", "-w", "--tab", "--coords", "-c", "--offset", "--offset-coords", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"],
                            values: ["--wait", "-w", "--coords", "-c", "--offset", "--offset-coords", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"])
        let typeSpec = spec(["--press", "-p", "--press-enter", "--enter", "--return", "--submit", "--clear", "--native", "--wait", "-w", "--tab"],
                            values: ["--press", "-p", "--wait", "-w"])
        let press = spec(["--native", "--wait", "-w", "--tab"],
                         values: ["--wait", "-w"])
        let drag = spec(["--native", "--wait", "-w", "--tab", "--coords", "-c", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"],
                        values: ["--wait", "-w", "--coords", "-c", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"])
        let hover = spec(["--tab", "--native", "--wait", "-w", "--coords", "-c", "--offset", "--offset-coords", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"],
                         values: ["--wait", "-w", "--coords", "-c", "--offset", "--offset-coords", "--offset-x", "--offset-y", "--x", "-x", "--y", "-y"])
        let select = spec(["--text", "--wait", "-w", "--tab"],
                          values: ["--text", "--wait", "-w"])
        let scroll = spec(["--tab", "--native", "-n", "--target", "-t", "--selector", "-s", "--to"],
                          values: ["--target", "-t", "--selector", "-s", "--to"])
        let waitSpec = spec(["--mode", "-m", "--duration", "--timeout", "--selector", "-s", "--target", "-t", "--url", "--text", "--state", "--tab"],
                            values: ["--mode", "-m", "--duration", "--timeout", "--selector", "-s", "--target", "-t", "--url", "--text", "--state"])
        let findSpec = spec(["--role", "-r", "--text", "--selector", "-s", "--viewport", "-v", "--viewportOnly", "--ref-only", "--tab"],
                            values: ["--role", "-r", "--text", "--selector", "-s"])
        let dialog = spec(["--policy", "--response", "--tab"], values: ["--policy", "--response"])
        let ext = spec(["--tab"])
        let tabs = spec(["--wait", "-w", "--json", "-j"])
        let evalSpec = spec(["--world", "--tab"], values: ["--world"])
        let shot = spec(["--clip", "-c", "--element", "-e", "--labeled", "-l", "--tab", "--crop", "--som-crop", "--scale", "--full-page", "--fullpage"],
                        values: ["--clip", "-c", "--element", "-e", "--scale"])
        let pdf = spec(["--clip", "-c", "--tab", "--json", "-j"],
                       values: ["--clip", "-c"])
        let session = spec(["--tab", "--json", "-j"])
        let extract = spec(["--mode", "-m", "--tab", "--json", "-j"], values: ["--mode", "-m"])
        let upload = spec(["--tab"])
        let storage = spec(["--tab", "--json", "-j", "--raw", "--session", "--type", "-t"], values: ["--type", "-t"])
        let console = spec(["--tab", "--level", "-l", "--clear", "-c", "--json", "-j"], values: ["--level", "-l"])
        let network = spec(["--tab", "--filter", "-f", "--body", "-b", "--clear", "-c", "--json", "-j"], values: ["--filter", "-f", "--body", "-b"])
        let cookies = spec(["--domain", "-d", "--path", "--secure", "--all-domains", "--all", "-a", "--raw", "--tab", "--json", "-j"], values: ["--domain", "-d", "--path"])
        let downloads = spec(["--wait", "-w", "--timeout", "-t", "--delete", "-d", "--clear", "--json", "-j", "--filename", "-f"], values: ["--timeout", "-t", "--delete", "-d", "--filename", "-f"])
        let token = spec(["--header", "-H", "--json", "-j"])
        let playbook = spec(["--tab", "--wait", "-w", "--name", "--var", "-V", "--param"], values: ["--name", "--wait", "-w", "--var", "-V", "--param"])
        let route = spec(["--tab", "--status", "--body", "--header"], values: ["--status", "--body", "--header"])
        let hitl = spec(["--tab"])

        return [
            "snap": snap, "snapshot": snap,
            "diff": diff,
            "open": open, "nav": open, "navigate": open, "goto": open,
            "back": nav, "forward": nav, "reload": nav,
            "click": click,
            "dblclick": dblclick, "double-click": dblclick,
            "type": typeSpec,
            "press": press,
            "drag": drag,
            "hover": hover,
            "select": select,
            "scroll": scroll,
            "wait": waitSpec,
            "find": findSpec,
            "dialog": dialog,
            "ext": ext, "extensions": ext,
            "tab": tabs, "tabs": tabs,
            "window": session, "windows": session,
            "eval": evalSpec, "evaluate": evalSpec,
            "shot": shot, "screenshot": shot,
            "pdf": pdf,
            "session": session,
            "extract": extract,
            "upload": upload,
            "storage": storage,
            "console": console,
            "network": network,
            "cookies": cookies, "cookie": cookies,
            "downloads": downloads, "download": downloads,
            "token": token,
            "playbook": playbook,
            "route": route,
            "hitl": hitl
        ]
    }()

    static var driverCommandNames: Set<String> {
        Set(commandSpecs.keys)
    }

    static let valueOptionKeys: Set<String> = commandSpecs.values.reduce(into: Set<String>()) { acc, spec in
        acc.formUnion(spec.valueOptions)
    }

    static func valueOptionKeys(for command: String) -> Set<String> {
        commandSpecs[command.lowercased()]?.valueOptions ?? valueOptionKeys
    }

    static func validateOptions(for command: String, args: ParsedArgs) -> String? {
        guard let spec = commandSpecs[command.lowercased()] else { return nil }
        let valid = spec.allowedOptions.union(globalOptions)
        for f in args.flags where !valid.contains(f) {
            return "dino \(command): unknown option '\(f)'"
        }
        for opt in args.options.keys where !valid.contains(opt) {
            return "dino \(command): unknown option '\(opt)'"
        }
        return nil
    }

    static func parseArguments(_ args: [String], command: String = "") -> ParsedArgs {
        var parsed = ParsedArgs()
        var i = 0
        let activeValueKeys = valueOptionKeys(for: command)

        while i < args.count {
            let token = args[i]

            if (token.hasPrefix("--") || token.hasPrefix("-")) && token != "-" {
                if let eqIdx = token.firstIndex(of: "=") {
                    let key = String(token[..<eqIdx])
                    let val = String(token[token.index(after: eqIdx)...])
                    parsed.options[key] = val
                    parsed.multiOptions[key, default: []].append(val)
                    i += 1
                    continue
                }

                if activeValueKeys.contains(token), i + 1 < args.count {
                    let nextTok = args[i + 1]
                    let isNegativeNumber = nextTok.range(of: #"^-\d+(\.\d+)?$"#, options: .regularExpression) != nil
                    let isWaitOption = (token == "--wait" || token == "-w")
                    let waitValidModes: Set<String> = ["auto", "stability", "stable", "selector", "networkidle", "network_idle", "navigation", "url", "timeout", "text", "state"]
                    let matchesWaitArg = !isWaitOption || waitValidModes.contains(nextTok.lowercased()) || Int(nextTok) != nil
                    if matchesWaitArg && (!nextTok.hasPrefix("-") || isNegativeNumber) {
                        parsed.options[token] = nextTok
                        parsed.multiOptions[token, default: []].append(nextTok)
                        i += 2
                        continue
                    }
                }

                parsed.flags.insert(token)
                i += 1
            } else {
                parsed.positionals.append(token)
                i += 1
            }
        }

        return parsed
    }

    // MARK: - Main Command Dispatcher

    @discardableResult
    static func execute(command: String, rawArgs: [String], port: UInt16?, socketPath: String?) -> Bool {
        guard let status = runCommand(command: command, rawArgs: rawArgs, port: port, socketPath: socketPath) else {
            return false
        }
        if status != 0 {
            exit(status)
        }
        return true
    }

    /// Executes a CLI subcommand in-process and returns its exit code without calling `exit()`,
    /// or `nil` if `command` is not a recognized driver command.
    static func runCommand(command: String, rawArgs: [String], port: UInt16? = nil, socketPath: String? = nil) -> Int32? {
        let args = parseArguments(rawArgs, command: command)
        let preferGUI = args.boolFlag(["--gui"])
        let preferWorker = args.boolFlag(["--worker"])
        let explicitPort = args.stringOption(["--port"]).flatMap(UInt16.init) ?? port
        let explicitSocket = args.stringOption(["--socket"]) ?? socketPath
        activeTargetExplicit = (explicitPort != nil || explicitSocket != nil)
        activePreferGUI = preferGUI
        activePreferWorker = preferWorker

        if args.boolFlag(["--help", "-h"]) {
            showCommandHelp(command.lowercased())
            return 0
        }

        if let errMsg = validateOptions(for: command, args: args) {
            emitError(errMsg)
            return 1
        }

        let target = DinoCLIManager.resolveTargetEndpoint(
            explicitPort: explicitPort,
            explicitSocket: explicitSocket,
            preferGUI: preferGUI,
            preferWorker: preferWorker
        )
        let activePort = target.port
        let activeSocket = target.socketPath

        do {
            switch command.lowercased() {
            case "snap", "snapshot":
                try handleSnap(args: args, port: activePort, socketPath: activeSocket)
            case "diff":
                try handleDiff(args: args, port: activePort, socketPath: activeSocket)
            case "open", "nav", "navigate", "goto":
                try handleOpen(args: args, port: activePort, socketPath: activeSocket)
            case "back":
                try handleNavAction("back", args: args, port: activePort, socketPath: activeSocket)
            case "forward":
                try handleNavAction("forward", args: args, port: activePort, socketPath: activeSocket)
            case "reload":
                try handleNavAction("reload", args: args, port: activePort, socketPath: activeSocket)
            case "click":
                try handleClick(args: args, port: activePort, socketPath: activeSocket, isDouble: false)
            case "dblclick", "double-click":
                try handleClick(args: args, port: activePort, socketPath: activeSocket, isDouble: true)
            case "type":
                try handleType(args: args, port: activePort, socketPath: activeSocket)
            case "press":
                try handlePress(args: args, port: activePort, socketPath: activeSocket)
            case "drag":
                try handleDrag(args: args, port: activePort, socketPath: activeSocket)
            case "hover":
                try handleHover(args: args, port: activePort, socketPath: activeSocket)
            case "select":
                try handleSelect(args: args, port: activePort, socketPath: activeSocket)
            case "scroll":
                try handleScroll(args: args, port: activePort, socketPath: activeSocket)
            case "wait":
                try handleWait(args: args, port: activePort, socketPath: activeSocket)
            case "find":
                try handleFind(args: args, port: activePort, socketPath: activeSocket)
            case "dialog":
                try handleDialog(args: args, port: activePort, socketPath: activeSocket)
            case "tabs", "tab":
                try handleTabs(args: args, port: activePort, socketPath: activeSocket)
            case "windows", "window":
                try handleWindows(args: args, port: activePort, socketPath: activeSocket)
            case "eval", "evaluate":
                try handleEval(args: args, port: activePort, socketPath: activeSocket)
            case "shot", "screenshot":
                try handleShot(args: args, port: activePort, socketPath: activeSocket)
            case "pdf":
                try handlePdf(args: args, port: activePort, socketPath: activeSocket)
            case "session":
                try handleSession(args: args, port: activePort, socketPath: activeSocket)
            case "extract":
                try handleExtract(args: args, port: activePort, socketPath: activeSocket)
            case "upload":
                try handleUpload(args: args, port: activePort, socketPath: activeSocket)
            case "ext", "extensions":
                try handleExtensions(args: args, port: activePort, socketPath: activeSocket)
            case "storage":
                try handleStorage(args: args, port: activePort, socketPath: activeSocket)
            case "cookies", "cookie":
                try handleCookies(args: args, port: activePort, socketPath: activeSocket)
            case "console":
                try handleConsole(args: args, port: activePort, socketPath: activeSocket)
            case "network":
                try handleNetwork(args: args, port: activePort, socketPath: activeSocket)
            case "downloads", "download":
                try handleDownloads(args: args, port: activePort, socketPath: activeSocket)
            case "token":
                try handleToken(args: args)
            case "playbook":
                try handlePlaybook(args: args, port: activePort, socketPath: activeSocket)
            case "route":
                try handleRoute(args: args, port: activePort, socketPath: activeSocket)
            case "hitl":
                try handleHitl(args: args, port: activePort, socketPath: activeSocket)
            case "headless":
            emitOutput("""
            Usage: dino headless [options]

            Run Dino in the foreground without Dock UI while streaming worker logs.

            Options:
              --profile <type>         Profile partition: agent (default), ephemeral, user
              --proxy <url>            HTTP or SOCKS5 proxy URL
              --idle-timeout <s>       Auto-reap idle countdown in seconds (ephemeral: 60s; agent: disabled)
              --no-reap                Disable auto-reaping idle shutdown
              --port <port>            Explicit loopback HTTP port
              --socket <path>          Explicit Unix domain socket path
            """)

        case "version":
            emitOutput("""
            Usage: dino version

            Print the installed Dino version and build number.
            """)

        default:
                return nil
            }
            return 0
        } catch let exitErr as CLIExitError {
            return exitErr.code
        } catch {
            emitError("dino \(command): \(error.localizedDescription)")
            return 1
        }
    }

    static func showCommandHelp(_ cmd: String) {
        switch cmd {
        case "snap", "snapshot":
            emitOutput("""
            Usage: dino snap [options]

            Capture an accessibility tree snapshot of the active page.

            Options:
              -v, --viewport           Limit snapshot to currently visible viewport
              --all                    Capture full DOM tree (overrides viewport filter)
              -r, --role <role>        Filter elements by accessibility role (e.g. link, button, textbox)
              --text <query>           Filter elements containing text (case-insensitive substring)
              -t, --target <ref|sel>   Scope snapshot to a subtree rooted at an element ref or selector
              --depth <n>              Limit traversal depth relative to target root
              --limit <n>              Maximum elements to return (default: 50)
              --offset <n>             Starting index offset for element pagination
              --coords                 Include bounding coordinates and normalized [top,left,bottom,right] boxes
              --track                  Track element mutations across snapshots (tags [NEW] and returns +/- counts)
              -u, --unrestricted       Bypass 250-element limit in JSON mode
              -j, --json               Output raw JSON AST instead of markdown accessibility text
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "diff":
            emitOutput("""
            Usage: dino diff [options]

            Inspect DOM mutations (added, removed, changed elements) since the previous action.

            Options:
              -v, --viewport           Limit mutation diff to visible viewport
              -j, --json               Output full structured diff JSON
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "open", "nav", "navigate", "goto":
            emitOutput("""
            Usage: dino open <url> [options]

            Navigate the active or specified tab to a URL.

            Arguments:
              <url>                    Target URL or domain (e.g. https://example.com)

            Options:
              -l, --allow-local-files  Allow loading file:// local filesystem URLs
              -w, --wait [mode]        Wait after navigation (auto, networkidle, navigation, timeout)
              -s, --snap               Capture snapshot immediately after navigation
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "back", "forward", "reload":
            emitOutput("""
            Usage: dino \(cmd) [options]

            Navigate browser history or reload the tab.

            Options:
              -w, --wait [mode]        Wait after navigation (auto, networkidle, navigation, stability)
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "click", "dblclick", "double-click":
            emitOutput("""
            Usage: dino click <ref|selector> [options]

            Click on an element using its snapshot reference or CSS selector.

            Arguments:
              <ref|selector>           Element reference (e.g. e5, f1:e2) or CSS selector

            Options:
              --right, -r              Trigger context menu / right-click
              --double, -d             Double-click element
              --force                  Click even if hidden or obscured by an overlay
              -c, --coords <x,y>       Click at exact viewport coordinates
              --offset-x <px>          Horizontal offset relative to element center
              --offset-y <px>          Vertical offset relative to element center
              --context-menu           Open context menu on element
              --native                 Dispatch native hardware events (GUI mode only)
              -w, --wait [mode]        Wait after click (auto, networkidle, stability)
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "type":
            emitOutput("""
            Usage: dino type <ref|selector> <text> [options]

            Type text into an input field or contenteditable element.

            Arguments:
              <ref|selector>           Element reference (e.g. e3) or CSS selector
              <text>                   Text string to type

            Options:
              --submit                 Submit the enclosing form after typing
              -p, --press <key>        Press a key chord after typing (e.g. Enter, Tab, Escape)
              --clear                  Clear existing input before typing
              --native                 Dispatch native hardware events via macOS CGEvent
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "press":
            emitOutput("""
            Usage: dino press <key> [options]

            Send a keyboard key press or key chord to the active page.

            Arguments:
              <key>                    Key or chord (e.g. Enter, Escape, Tab, Backspace, Meta+A, Control+C)

            Options:
              --native                 Dispatch native hardware events via macOS CGEvent
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "drag":
            emitOutput("""
            Usage: dino drag <source-ref> <dest-ref> [options]

            Drag an element to a destination element.

            Arguments:
              <source-ref>             Source element reference (e.g. e2)
              <dest-ref>               Destination element reference (e.g. e8)

            Options:
              --native                 Dispatch native hardware events via macOS CGEvent
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "hover":
            emitOutput("""
            Usage: dino hover <ref|selector> [options]

            Hover the mouse cursor over an element.

            Arguments:
              <ref|selector>           Element reference (e.g. e5) or CSS selector

            Options:
              -c, --coords <x,y>       Hover at explicit coordinates relative to viewport or element
              --offset-x <px>          Horizontal hover offset in pixels
              --offset-y <px>          Vertical hover offset in pixels
              --native                 Dispatch native hardware events via macOS CGEvent
              -w, --wait [mode]        Wait after hover (auto, stability, networkidle)
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "select":
            emitOutput("""
            Usage: dino select <ref|selector> <value> [options]

            Select an option in a dropdown element.

            Arguments:
              <ref|selector>           Element reference (e.g. e4) or CSS selector
              <value>                  Option value or visible text to select

            Options:
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "scroll":
            emitOutput("""
            Usage: dino scroll [direction|to] [amount|target] [options]

            Scroll the page or bring a target element into view.

            Arguments:
              [direction]              Scroll direction: down, up, left, right, top, bottom (default: down)
              [amount]                 Scroll distance in pixels (default: 300)

            Options:
              -t, --target <ref|sel>   Scroll specified element into view
              -s, --selector <sel>     Scroll CSS selector target into view
              --to <ref|sel>           Scroll target element or selector into view
              -n, --native             Dispatch native scroll wheel event
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "wait":
            emitOutput("""
            Usage: dino wait [timeoutMs] [options]

            Wait for page settlement, selector, URL pattern, or timeout.

            Arguments:
              [timeoutMs]              Timeout in milliseconds (default: 5000)

            Options:
              --mode <mode>            Wait mode: auto, stability, selector, text, state, url, networkidle, navigation, timeout
              -s, --selector <sel>     CSS selector to wait for (when --mode selector)
              --text <query>           Wait for text substring to appear in element or document
              --state <state>          Wait for element state: visible, hidden, enabled, disabled, checked, focused
              --url <pattern>          URL substring to wait for (when --mode url)
              --duration <ms>          Fixed delay in milliseconds (when --mode timeout)
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "tabs", "tab":
            emitOutput("""
            Usage: dino \(cmd) [subcommand] [args] [options]

            Inspect and manage browser tabs.

            Subcommands:
              (no args)                List open tabs with IDs, titles, and URLs
              new [url]                Open a new tab (optionally navigating to URL)
              close [id|idx]           Close a tab by index or ID (default: active tab)
              focus <id|idx>           Switch active focus to a tab (alias: switch)
              tier <id|idx> <tier>     Set tab memory tier: hot, warm, or cold

            Options:
              -j, --json               Output raw JSON (includes openerTabId & tier details)
            """)

        case "windows", "window":
            emitOutput("""
            Usage: dino \(cmd) [subcommand] [args] [options]

            Inspect and manage browser windows.

            Subcommands:
              (no args)                List open windows with IDs and tab counts
              new                      Open a new browser window
              focus <id|idx>           Focus a window by index or ID (alias: switch)
              close [id|idx]           Close a window by index or ID (default: active)

            Options:
              -j, --json               Output raw JSON
            """)

        case "eval", "evaluate":
            emitOutput("""
            Usage: dino eval <expression> [options]

            Execute JavaScript expression in page context.

            Arguments:
              <expression>             JavaScript expression to evaluate

            Options:
              --world <isolated|page>  Execution world: isolated (default) or page
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "shot", "screenshot":
            emitOutput("""
            Usage: dino shot [filepath] [options]

            Capture a PNG screenshot of the page or an element.

            Arguments:
              [filepath]               Output PNG path (prints to ~/.dino/screenshots if omitted, '-' for stdout pipe)

            Options:
              -l, --labeled            Annotate interactive elements with numbered visual badges
              -e, --element <ref|sel>  Capture only a specific element
              -c, --clip <x,y,w,h>     Capture a specific viewport bounding box
              --crop                   Auto-crop to active container/modal (Set-of-Marks)
              --scale <n>              Resolution scale factor (e.g. 1 for 1x logical downsampling)
              --full-page              Capture full document scrollHeight
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "pdf":
            emitOutput("""
            Usage: dino pdf [filepath] [options]

            Generate a pixel-perfect vector PDF of the current page.

            Arguments:
              [filepath]               Output PDF path (defaults to ~/.dino/pdfs/ if omitted, '-' for stdout pipe)

            Options:
              -c, --clip <x,y,w,h>     Clip PDF bounds to specific box
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "session":
            emitOutput("""
            Usage: dino session <save|restore> [name|path] [options]

            Manage portable browser session states (Playwright storageState.json format).

            Subcommands:
              save [name|path]         Export all active cookies and localStorage to session file
              restore <name|path>      Import cookies and localStorage from session file

            Options:
              -j, --json               Output raw session JSON to stdout
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "extract":
            emitOutput("""
            Usage: dino extract [selector] [options]

            Extract structured data from the page with 0 tokens using native DOM heuristics.

            Arguments:
              [selector]               Target table, container, or card list selector (e.g. 'table', '.item')

            Options:
              -m, --mode <mode>        Extraction mode: auto, table, jsonld, records (default: auto)
              -j, --json               Output sanitized structured JSON without boundary comments
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "upload":
            emitOutput("""
            Usage: dino upload <ref|selector> <filepath...> [options]

            Set files on a file input (<input type="file">) element.

            Arguments:
              <ref|selector>           Element reference or CSS selector
              <filepath...>            One or more file paths to upload

            Options:
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "find":
            emitOutput("""
            Usage: dino find [options]

            Fast element lookup returning target ref in minimal tokens (~15 tokens).

            Options:
              -r, --role <role>        Filter by accessibility role (e.g. button, link, textbox)
              --text <query>           Filter by visible text or value substring
              -s, --selector <sel>     Filter by CSS selector
              --ref-only               Print bare element ref only (e.g. 'e1')
              -v, --viewport           Limit search to visible viewport
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "dialog":
            emitOutput("""
            Usage: dino dialog [action|policy] [options]

            Inspect, accept, dismiss, or configure policy for JavaScript dialogs (alert/confirm/prompt).

            Subcommands / Arguments:
              (no args)                Inspect current dialog policy, pending dialogs, and last dialog
              accept                   Accept currently pending or future dialogs
              dismiss                  Dismiss currently pending or future dialogs
              wait                     Set policy to 'wait' so dialogs remain open until explicitly resolved

            Options:
              --policy <policy>        Set dialog handling policy: accept, dismiss, wait
              --response <text>        Prompt text response string (for window.prompt)
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "ext", "extensions":
            emitOutput("""
            Usage: dino ext [subcommand] [args]

            Inspect and manage installed WebExtensions.

            Subcommands:
              (no args)                List installed extensions and their status
              toggle <id>              Toggle enabled state of an extension
              enable <id>              Enable an installed extension
              disable <id>             Disable an installed extension
            """)

        case "cookies", "cookie":
            emitOutput("""
            Usage: dino cookies [get|set|clear] [args] [options]

            Inspect and manage browser cookies.

            Commands:
              get                      List cookies for current or specified domain (default)
              set <name> <value>       Set a cookie value
              clear                    Clear cookies for domain

            Options:
              -d, --domain <domain>    Filter or target specific domain
              -a, --all, --all-domains Include cookies across all domains
              --path <path>            Cookie path (default: /)
              --secure                 Mark cookie as secure
              --raw                    Include unredacted secret cookie values
              -j, --json               Output raw JSON
              --tab <id|idx>           Target specific tab by index or ID
            """)

        case "storage":
            emitOutput("""
            Usage: dino storage [get|set|clear] [args] [options]

            Inspect and manage web storage (localStorage, sessionStorage) and cookies.

            Subcommands:
              get [key]                Get all storage or specific key
              set <key> <val>          Set storage key to value
              clear                    Clear all storage and cookies

            Options:
              --session                Target sessionStorage instead of localStorage
              --raw                    Include unredacted token/secret values
              --json, -j               Output raw JSON
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "console":
            emitOutput("""
            Usage: dino console [level] [options]

            Inspect JavaScript console logs, warnings, and errors.

            Arguments:
              [level]                  Filter by log level (log, warn, error)

            Options:
              -l, --level <level>      Filter by log level (log, warn, error)
              -c, --clear              Clear console buffer after reading
              -j, --json               Output raw JSON entries
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "network":
            emitOutput("""
            Usage: dino network [filter] [options]

            Inspect network requests, HTTP statuses, and timings.

            Arguments:
              [filter]                 Filter requests (errors, success, or status code e.g. 404)

            Options:
              -f, --filter <filter>    Filter requests (errors, success, or status code)
              -b, --body [idx|url]     Include response body previews (or full fenced body for index/URL substring)
              -c, --clear              Clear network log
              -j, --json               Output raw JSON entries
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "downloads", "download":
            emitOutput("""
            Usage: dino downloads [subcommand] [options]

            Inspect and manage downloaded files.

            Subcommands:
              (no args)                List all completed downloads
              list                     List all completed downloads
              last                     Inspect most recent download
              dir, path                Print downloads directory path
              wait                     Wait for in-progress download to complete
              delete <file>            Delete downloaded file by filename

            Options:
              -w, --wait               Wait for next download to finish
              -t, --timeout <ms>       Wait timeout in milliseconds (default: 10000)
              -d, --delete <file>      Delete downloaded file
              -j, --json               Output raw JSON
            """)

        case "token":
            emitOutput("""
            Usage: dino token [options]

            Display the agent authentication token for HTTP REST and WebSocket requests.

            Options:
              -H, --header             Output formatted HTTP Authorization header
              -j, --json               Output raw JSON with token field
            """)

        case "playbook":
            emitOutput("""
            Usage: dino playbook <subcommand> [options]

            Record and deterministically replay macros with zero LLM tokens.

            Subcommands:
              record [name]            Start recording actions into a playbook
              stop                     Stop recording and save playbook to ~/.dino/playbooks/
              run, replay <name>       Replay a saved playbook deterministically
              list                     List all saved playbooks
              export <name>            Export playbook steps as JSON
              delete, rm <name>        Delete a saved playbook

            Options:
              -V, --var, --param k=v   Substitute variables during replay (e.g. -V query="hello")
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "route":
            emitOutput("""
            Usage: dino route <subcommand> [options]

            Intercept, mock, or block network requests matching URL glob patterns.

            Subcommands:
              block <pattern>          Block requests matching pattern incl. <script>/subresources
              mock <pattern> [body]    Mock fetch()/XHR/main-frame response body & status (default: 200)
              list                     List active routing and blocking rules
              clear                    Clear all active network routes

            Options:
              --status <status>        HTTP status code for mock responses (default: 200)
              --body <body>            Mock response body (JSON string or text)
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "hitl":
            emitOutput("""
            Usage: dino hitl [subcommand] [options]

            Inspect and manage Human-in-the-Loop security challenge gates (Turnstile, reCAPTCHA, 2FA).

            Subcommands:
              status                   Check current HITL status (default)
              resolve                  Mark active challenge as resolved and unblock automation

            Options:
              --tab <id|idx>           Target specific tab by index or ID (default: active tab)
            """)

        case "start", "daemon":
            emitOutput("""
            Usage: dino start [options]

            Run Dino as a background daemon or spawn concurrent headless agent workers.

            Options:
              --profile <type>         Profile partition: agent (default), ephemeral, user
              --proxy <url>            HTTP or SOCKS5 proxy URL (e.g. http://127.0.0.1:8080)
              --idle-timeout <s>       Auto-reap idle countdown in seconds (ephemeral: 60s; agent: disabled)
              --no-reap                Disable auto-reaping idle shutdown
              --port <port>            Explicit loopback HTTP port (default: auto-allocated)
              --socket <path>          Explicit Unix domain socket path
            """)

        case "stop":
            emitOutput("""
            Usage: dino stop [options]

            Stop running Dino workers or instances.

            Options:
              --workers                Target all headless workers only (keeps GUI active)
              --gui                    Target GUI instance only
              --all                    Target all Dino instances (GUI + workers)
            """)

        case "status":
            emitOutput("""
            Usage: dino status [options]

            Check running Dino GUI and headless worker status, ports, and sockets.

            Options:
              --port <port>            Check specific port
            """)

        case "mcp":
            emitOutput("""
            Usage: dino mcp [subcommand] [options]

            Run Model Context Protocol (MCP) server over stdio for AI agents.

            Subcommands:
              (no args)                Start MCP server over stdio (JSON-RPC)
              install [target]         Auto-register in Claude Desktop, Cursor, or Windsurf
              config                   Print JSON configuration snippet for MCP registration

            Options:
              --claude                 Target Claude Desktop for install
              --cursor                 Target Cursor for install
              --windsurf               Target Windsurf for install
            """)

        case "headless":
            emitOutput("""
            Usage: dino headless [options]

            Run Dino in the foreground without Dock UI while streaming worker logs.

            Options:
              --profile <type>         Profile partition: agent (default), ephemeral, user
              --proxy <url>            HTTP or SOCKS5 proxy URL
              --idle-timeout <s>       Auto-reap idle countdown in seconds (ephemeral: 60s; agent: disabled)
              --no-reap                Disable auto-reaping idle shutdown
              --port <port>            Explicit loopback HTTP port
              --socket <path>          Explicit Unix domain socket path
            """)

        case "version":
            emitOutput("""
            Usage: dino version

            Print the installed Dino version and build number.
            """)

        default:
            emitOutput("No detailed help available for command '\(cmd)'. Run 'dino help' for all commands.")
        }
    }

}
