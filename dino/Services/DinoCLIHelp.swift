//
//  DinoCLIHelp.swift
//  dino
//

import Foundation
import AppKit

extension DinoCLIManager {
    /// Emits an error message to stderr.
    static func emitError(_ message: String) {
        let formatted = "\(message)\n"
        if let data = formatted.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }


    // MARK: - Subcommand Implementations

    static func handleVersion() {
        let version = DinoVersion.currentVersion
        let build = DinoVersion.currentBuild
        print("dino version \(version) (build \(build))")
        exit(0)
    }

    static func handleHelp() {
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
          --proxy <url>       HTTP or SOCKS5 proxy URL (for start/headless)
          --idle-timeout <s>  Worker auto-reap idle countdown in seconds (ephemeral: 60s; agent: disabled)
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
          open, goto, nav <url> Navigate active tab to URL (--allow-local-files for file://)
          click <ref>         Click element by reference (e.g. e5)
          dblclick <ref>      Double-click element by reference (or click -d/--double)
          type <ref> <text>   Type text into input field (e.g. e2)
          press <key>         Dispatch key chord (e.g. Enter, Meta+A)
          drag <from> <to>    Drag source element to destination element
          hover <ref>         Hover over element
          select <ref> <val>  Select dropdown option by value or text
          scroll [dir] [px]   Scroll active page (default: down 300)
          wait [ms]           Wait for page stability, selector, text, url, or state
          dialog [action]     Inspect, accept, dismiss, or configure dialog handling
          ext [subcommand]    Inspect and manage installed WebExtensions
          tabs                List open tabs in clean tabular format
          tab new [url]       Open a new tab
          tab switch <id|idx> Switch active tab by index (1-based) or ID
          tab close [id|idx]  Close tab by index or ID (default: active)
          windows             List open browser windows
          window <subcmd>     Manage windows (new, focus <id|idx>, close [id|idx])
          eval <script>       Evaluate JavaScript and print result
          shot [file]         Capture screenshot (saves PNG or '-' for stdout)
          pdf [file]          Export vector PDF (saves PDF or '-' for stdout)
          extract [sel]       Extract structured data (auto, table, jsonld, records)
          session <op>        Save or restore Playwright-format storageState
          cookies [op]        Get, set, or clear domain cookies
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
          --native            Dispatch native hardware events (GUI mode only)
          --force             Bypass occlusion/hidden check (for click/dblclick)
          --allow-local-files Allow file:// navigation (for open/goto)
          --right, -r         Trigger context menu / right-click (for click)
          --double, -d        Trigger double-click (for click)
          --submit            Press Enter after typing (for type)
          --clear             Clear input field before typing (for type)
          --json, -j          Output raw JSON AST (for snap/diff/console/network/cookies)
          -v, --viewport      Capture viewport elements only (for snap/find)
          --all               Include full page without default 50-element cap (for snap)
          -t, --target <ref>  Target subtree or element ID (for snap)
          -r, --role <role>   Filter elements by ARIA role (for snap/find)
          --text <query>      Filter by text (for snap/find/wait)
          --url <pattern>     URL substring/regex pattern (for wait)
          --duration <ms>     Fixed wait duration in milliseconds (for wait)
          --state <state>     Filter by state (for wait: visible, enabled, checked)
          --mode <mode>       Wait mode: auto, stability, selector, text, state, url, networkidle, navigation, timeout
          --tab <id|idx>      Target specific tab by index or ID
          -l, --labeled       Render element ID badges on screenshot (for shot)
          --crop              Auto-crop to active container/modal (for shot)
        """
        print(helpText)
        exit(0)
    }

}
