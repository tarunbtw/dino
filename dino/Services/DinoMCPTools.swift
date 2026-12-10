//
//  DinoMCPTools.swift
//  dino
//
//  Created by tarun on 16/10/26.
//

import Foundation

nonisolated extension DinoMCPServer {
    // MARK: - Tool Definitions Manifest
    static let toolsManifest: [[String: Any]] = [
        [
            "name": "dino_status",
            "description": "Check if Dino browser engine is active, get version, tab counts, active page info, and engine capabilities.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_tabs",
            "description": "List all open tabs in Dino with their ID, title, URL, active state, and loading status.",
            "inputSchema": [
                "type": "object",
                "properties": [:] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_new_tab",
            "description": "Open a new tab in Dino. Optionally provide a URL to load immediately.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "url": ["type": "string", "description": "URL to navigate to (optional)"],
                    "select": ["type": "boolean", "description": "Whether to switch to the new tab immediately (default true)"],
                    "isIncognito": ["type": "boolean", "description": "Open as incognito / private tab (default false)"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_switch_tab",
            "description": "Switch the active focused tab in Dino by tab ID.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Tab UUID string"]
                ] as [String: Any],
                "required": ["id"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_close_tab",
            "description": "Close a tab in Dino by tab ID.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Tab UUID string"]
                ] as [String: Any],
                "required": ["id"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_navigate",
            "description": "Navigate the active tab to a new URL, or navigate browser history (back, forward, reload).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "url": ["type": "string", "description": "Complete destination URL (e.g. https://github.com)"],
                    "action": [
                        "type": "string",
                        "enum": ["url", "back", "forward", "reload"],
                        "description": "Navigation action. If not specified, defaults to 'url'."
                    ] as [String: Any],
                    "allowLocalFiles": [
                        "type": "boolean",
                        "description": "Explicitly allow navigation to file:// URLs (default false)"
                    ],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_snapshot",
            "description": "Capture a token-optimized semantic perception tree (typically 300–1,200 tokens depending on page density, vs 50k–100k+ raw HTML). Extracts visible interactive elements, semantic headings (h1-h3), text content (list items, paragraphs, table cells), and images across light and Shadow DOM with assigned IDs ([e1], [e2], ...), bounding coordinates, tag names, roles, accessible text, image src URLs, and occlusion states.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "limit": ["type": "number", "description": "Maximum number of elements to include in semantic tree (default 100)"],
                    "offset": ["type": "number", "description": "Starting offset for element pagination in dense pages (default 0)"],
                    "viewportOnly": ["type": "boolean", "description": "When true, only include elements currently inside the visible viewport"],
                    "includeText": ["type": "boolean", "description": "When true (default), include non-interactive text content (li, p, td, th) for outcome verification"],
                    "role": ["type": "string", "description": "Optional filter: match elements by role or tag (e.g. 'button', 'input', 'heading')"],
                    "text": ["type": "string", "description": "Optional filter: case-insensitive substring match against element text/value/label"],
                    "target": ["type": "string", "description": "CSS selector or element ID (e.g. '#modal', 'e5') to scope snapshot perception to that subtree"],
                    "depth": ["type": "number", "description": "Maximum tree depth relative to target/root (e.g. 1 for direct children, 2 for grandchildren)"],
                    "track": ["type": "boolean", "description": "Track element mutations across snapshots. Tags new elements with [NEW] and returns mutation counts"],
                    "mode": ["type": "string", "enum": ["text", "json"], "description": "Perception output format. 'text' returns compact markdown summary (~20 tokens/el, ~700 tokens full page, recommended); 'json' returns raw AST array (~110 tokens/el, clamped to 250 unless unrestricted: true) (default: 'text')"] as [String: Any],
                    "unrestricted": ["type": "boolean", "description": "When true, bypasses the 250 element limit in JSON mode (caution: dense pages can consume 100k+ tokens; prefer mode: 'text')"],
                    "tabId": ["type": "string", "description": "Optional tab UUID to inspect instead of the active tab"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_action",
            "description": "Execute an atomic interaction in the active tab (click, right_click, context_menu, hover, type, clear, press key chord, selectOption, scroll, drag, highlight, upload). Best used with elementId from dino_snapshot (e.g. 'e1') or CSS selector fallback. Supports element-to-element drag via toElementId. Fully compatible with React controlled components.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "type": [
                        "type": "string",
                        "enum": ["click", "dblclick", "right_click", "context_menu", "hover", "type", "clear", "press", "selectOption", "scroll", "drag", "highlight", "upload", "native_click", "native_right_click", "native_context_menu", "native_hover", "native_type", "native_press", "native_drag"],
                        "description": "Type of action to execute"
                    ] as [String: Any],
                    "elementId": ["type": "string", "description": "Target element ID from dino_snapshot (e.g. 'e1', 'e2', or subframe 'f1:e1')"],
                    "target": ["type": "string", "description": "Alias for elementId or CSS selector"],
                    "selector": ["type": "string", "description": "CSS selector fallback if elementId is not used (e.g. '.todo-list li .toggle')"],
                    "toElementId": ["type": "string", "description": "Destination element ID from dino_snapshot (e.g. 'e8') for element-to-element drag without manual coordinates"],
                    "toTarget": ["type": "string", "description": "Destination element ID or CSS selector for drag action"],
                    "text": ["type": "string", "description": "Text to enter (for 'type' action) or key name / chord (for 'press' action, e.g. 'Enter', 'Meta+A')"],
                    "clear": ["type": "boolean", "description": "When true, clears the input field before typing"],
                    "modifiers": ["type": "array", "items": ["type": "string"], "description": "Optional keyboard modifiers for press/click (e.g. ['Shift', 'Meta'])"] as [String: Any],
                    "native": [
                        "type": "boolean",
                        "description": "Dispatch native AppKit/CoreGraphics hardware input (sets isTrusted: true for Canvas, WebGL, Monaco, and verification sliders)"
                    ],
                    "paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Array of local file paths (absolute or tilde ~/...) to upload (for 'upload' action)"
                    ] as [String: Any],
                    "optionValue": ["type": "string", "description": "Option value to choose for 'selectOption'"],
                    "optionText": ["type": "string", "description": "Option visible text to choose for 'selectOption'"],
                    "x": ["type": "number", "description": "Viewport X coordinate fallback"],
                    "y": ["type": "number", "description": "Viewport Y coordinate fallback"],
                    "toX": ["type": "number", "description": "Destination X coordinate for drag action (if toElementId is not used)"],
                    "toY": ["type": "number", "description": "Destination Y coordinate for drag action (if toElementId is not used)"],
                    "scrollDeltaY": ["type": "number", "description": "Pixels to scroll down (positive) or up (negative) for 'scroll'"],
                    "scrollDeltaX": ["type": "number", "description": "Pixels to scroll right (positive) or left (negative) for 'scroll'"],
                    "direction": ["type": "string", "enum": ["up", "down", "left", "right"], "description": "Scroll direction fallback"] as [String: Any],
                    "amount": ["type": "number", "description": "Pixels to scroll for direction fallback"],
                    "force": ["type": "boolean", "description": "When true, bypass occlusion check and click target directly even if covered by an overlay"],
                    "submit": ["type": "boolean", "description": "When true, submit form or press Enter after typing"],
                    "blur": ["type": "boolean", "description": "When true, blur element after typing to trigger commit"],
                    "key": ["type": "string", "description": "Key name or chord to press (e.g. 'Enter', 'Tab', 'Escape', 'Meta+A')"],
                    "dialogPolicy": [
                        "type": "string",
                        "enum": ["accept", "dismiss", "wait"],
                        "description": "Optional dialog response policy to apply before executing action ('accept', 'dismiss', or 'wait' to hold)"
                    ] as [String: Any],
                    "dialogResponse": ["type": "string", "description": "Optional default response string for prompt dialogs"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "required": ["type"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_upload",
            "description": "Upload one or more local files to a file input, upload dropzone, or label on the active page without triggering modal system dialogs.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "elementId": ["type": "string", "description": "Element reference from dino_snapshot (e.g. 'e1') or CSS selector of the file input/button"],
                    "paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Array of local file paths (absolute or tilde ~/...) to upload"
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "required": ["elementId", "paths"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_find",
            "description": "Quickly locates a single interactive element ref (e.g. 'e5') matching a role, text, or selector in ~15 tokens, avoiding the token cost of a full page snapshot.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "role": ["type": "string", "description": "ARIA role filter (e.g. 'button', 'textbox', 'searchbox', 'link')"],
                    "text": ["type": "string", "description": "Substring match against element text, value, or placeholder"],
                    "selector": ["type": "string", "description": "CSS selector to locate element"],
                    "viewportOnly": ["type": "boolean", "description": "Only consider elements currently inside viewport"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_extensions",
            "description": "List installed WebExtensions in Dino, inspect their status and declared permissions, or toggle them enabled/disabled.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["list", "toggle", "enable", "disable"],
                        "description": "Action to perform. Default: 'list'."
                    ] as [String: Any],
                    "id": ["type": "string", "description": "Extension ID to enable, disable, or toggle"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_wait",
            "description": "Wait for page settlement, DOM mutation stability, a specific CSS selector, dynamic text to appear, element state change, URL pattern, network requests to become idle, navigation to complete, or a timeout before continuing execution.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "mode": [
                        "type": "string",
                        "enum": ["auto", "stability", "selector", "text", "state", "timeout", "networkidle", "navigation", "url"],
                        "description": "Wait mode. Default: 'auto' (automatically checks navigation, inflight network requests, selector readiness, and DOM mutation stability)."
                    ] as [String: Any],
                    "selector": ["type": "string", "description": "CSS selector to wait for (if provided, auto-wait also verifies element readiness)"],
                    "text": ["type": "string", "description": "Text substring to wait for on page or inside selector (used for 'text' mode)"],
                    "state": [
                        "type": "string",
                        "enum": ["visible", "hidden", "enabled", "disabled", "checked", "unchecked", "focused"],
                        "description": "Element state to wait for on selector (used for 'state' mode)"
                    ] as [String: Any],
                    "urlPattern": ["type": "string", "description": "Substring or regex pattern to wait for in active URL (for 'navigation' or 'url' mode)"],
                    "quietMs": ["type": "number", "description": "Milliseconds of DOM mutation silence required for 'stability' (default: 250)"],
                    "timeoutMs": ["type": "number", "description": "Maximum milliseconds to wait before timing out (default: 5000)"],
                    "durationMs": ["type": "number", "description": "Duration in milliseconds for 'timeout' mode (default: 1000)"],
                    "idleMs": ["type": "number", "description": "Milliseconds of network silence required for 'networkidle' (default: 500)"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_cookies",
            "description": "Inspect, set, or clear session cookies in the active browser session for authentication and state management.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["get", "set", "clear"],
                        "description": "Cookie operation (default: get)"
                    ] as [String: Any],
                    "allDomains": ["type": "boolean", "description": "When true, inspect or clear cookies across all domains, not just the active tab domain"],
                    "name": ["type": "string", "description": "Cookie name (for 'set')"],
                    "value": ["type": "string", "description": "Cookie value (for 'set')"],
                    "domain": ["type": "string", "description": "Domain name for the cookie"],
                    "path": ["type": "string", "description": "Path for the cookie (default: '/')"],
                    "isSecure": ["type": "boolean", "description": "Secure cookie flag"],
                    "isHTTPOnly": ["type": "boolean", "description": "HTTP-only cookie flag"],
                    "expires": ["type": "number", "description": "Unix timestamp in seconds when the cookie expires"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_screenshot",
            "description": "Capture a GPU screenshot of the active tab. Set labeled=true to overlay numbered element badges [1], [2]. Set elementId (e.g. 'e2') or clip to crop to a specific element or region for cheaper vision tokens.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "labeled": ["type": "boolean", "description": "If true, renders vision-grounding element number badges over interactive nodes"],
                    "somCrop": ["type": "boolean", "description": "Auto-crop to semantic container or modal"],
                    "fullPage": ["type": "boolean", "description": "Capture full scrollable page dimensions"],
                    "scale": ["type": "number", "description": "Image resize scale factor"],
                    "elementId": ["type": "string", "description": "Optional element ID from dino_snapshot to crop screenshot to (e.g. 'e2')"],
                    "clip": [
                        "type": "object",
                        "properties": [
                            "x": ["type": "number"],
                            "y": ["type": "number"],
                            "width": ["type": "number"],
                            "height": ["type": "number"]
                        ] as [String: Any],
                        "required": ["x", "y", "width", "height"],
                        "description": "Optional viewport coordinates rectangle to crop screenshot to"
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_evaluate",
            "description": "Evaluate an arbitrary JavaScript expression in the active tab and return the output.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "script": ["type": "string", "description": "JavaScript code to execute"],
                    "world": [
                        "type": "string",
                        "enum": ["page", "isolated"],
                        "description": "Execution context world (default: isolated)"
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "required": ["script"],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_dialog",
            "description": "Inspect the last JavaScript dialog (alert/confirm/prompt) or configure response policy ('accept' | 'dismiss' | 'wait').",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "policy": [
                        "type": "string",
                        "enum": ["accept", "dismiss", "wait"],
                        "description": "Response policy for JavaScript dialogs ('accept', 'dismiss', or 'wait' to hold for inspection; default 'dismiss')"
                    ] as [String: Any],
                    "action": [
                        "type": "string",
                        "enum": ["accept", "dismiss"],
                        "description": "Immediate resolution action for any currently waiting dialog ('accept' | 'dismiss')"
                    ] as [String: Any],
                    "response": ["type": "string", "description": "Default text response for window.prompt dialogs"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_console",
            "description": "Inspect recent console log messages (log, warn, error) emitted by the page. Useful for diagnosing frontend issues without blind waits.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "clear": ["type": "boolean", "description": "When true, clears the console log buffer after reading (default: false)"],
                    "level": ["type": "string", "enum": ["all", "log", "warn", "error"], "description": "Filter by log level (default: all)"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_network",
            "description": "Inspect recent HTTP network requests (fetch/XHR) executed by the page, including methods, URLs, status codes, latencies, and errors.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "clear": ["type": "boolean", "description": "When true, clears the network log buffer after reading (default: false)"],
                    "statusFilter": ["type": "string", "enum": ["all", "errors", "success"], "description": "Filter requests (default: all)"] as [String: Any],
                    "includeBody": ["type": "boolean", "description": "Include captured response bodies (default: false)"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_downloads",
            "description": "List recent file downloads initiated in Dino browser, showing destination paths, sizes, and states.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "limit": ["type": "integer", "description": "Maximum number of recent downloads to return (default: 20)"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_wait_for_download",
            "description": "Wait for an active or impending file download to complete, returning the local disk path, file size, and SHA-256 checksum.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "timeoutMs": ["type": "integer", "description": "Maximum time to wait in milliseconds (default: 15000)"],
                    "since": ["type": "string", "description": "Optional ISO8601 timestamp; returns any download completed after this time"],
                    "filename": ["type": "string", "description": "Optional filename substring to wait for"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_storage",
            "description": "Inspect, set, or clear web storage (localStorage, sessionStorage) and cookies.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "operation": [
                        "type": "string",
                        "enum": ["get", "set", "clear"],
                        "description": "Storage operation to perform (default: 'get')"
                    ] as [String: Any],
                    "type": [
                        "type": "string",
                        "enum": ["all", "localStorage", "sessionStorage", "cookies"],
                        "description": "Storage partition to read, set, or clear (default: 'all')"
                    ] as [String: Any],
                    "key": ["type": "string", "description": "Single storage key (for 'set' or targeted 'clear')"],
                    "value": ["type": "string", "description": "Single storage value (for 'set' with 'key')"],
                    "raw": ["type": "boolean", "description": "Disable sensitive secret redaction when inspecting storage"],
                    "tabId": [
                        "type": "string",
                        "description": "Optional target tab UUID"
                    ],
                    "localStorage": [
                        "type": "object",
                        "description": "Key-value dictionary to set in localStorage"
                    ],
                    "sessionStorage": [
                        "type": "object",
                        "description": "Key-value dictionary to set in sessionStorage"
                    ]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_diff",
            "description": "Compute DOM mutation diff since last snapshot (~26 tokens).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "viewportOnly": ["type": "boolean", "description": "Limit diff to viewport elements"],
                    "mode": ["type": "string", "enum": ["text", "json"], "description": "Output format"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_extract",
            "description": "Extract structured tables, lists, links, or article content cleanly from the active page.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "selector": ["type": "string", "description": "Optional CSS selector scoping extraction"],
                    "target": ["type": "string", "description": "Alias for selector"],
                    "mode": ["type": "string", "enum": ["auto", "table", "list", "links", "article", "markdown"], "description": "Extraction mode"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_pdf",
            "description": "Export the active page as PDF and return base64 bytes.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "clip": [
                        "type": "object",
                        "properties": [
                            "x": ["type": "number"],
                            "y": ["type": "number"],
                            "width": ["type": "number"],
                            "height": ["type": "number"]
                        ] as [String: Any]
                    ] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_route",
            "description": "Block, mock, list, or clear intercepted network routes on a tab.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["list", "block", "mock", "clear"], "description": "Route operation"] as [String: Any],
                    "pattern": ["type": "string", "description": "URL pattern to block or mock"],
                    "status": ["type": "integer", "description": "Mock HTTP status code"],
                    "body": ["type": ["string", "object"], "description": "Mock response body"] as [String: Any],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_playbook",
            "description": "Record, stop, replay, list, export, or delete repeatable browser action playbooks.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["list", "record", "stop", "replay", "export", "delete"], "description": "Playbook operation"] as [String: Any],
                    "name": ["type": "string", "description": "Playbook name"],
                    "variables": ["type": "object", "description": "Template substitution parameters for replay"],
                    "actions": ["type": "array", "description": "Inline action list for replay"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ],
        [
            "name": "dino_session",
            "description": "Export or import browser cookies and localStorage session state.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["export", "import"], "description": "Session operation"] as [String: Any],
                    "cookies": ["type": "array", "description": "Cookies array to import"],
                    "origins": ["type": "array", "description": "Origin localStorage array to import"],
                    "tabId": ["type": "string", "description": "Optional target tab UUID"]
                ] as [String: Any],
                "additionalProperties": false
            ] as [String: Any]
        ]
    ]

    // MARK: - MCP Resources Manifest
    static let resourcesManifest: [[String: Any]] = [
        [
            "uri": "dino://tabs",
            "name": "Open Tabs",
            "description": "List of open tabs and their active states, URLs, and titles",
            "mimeType": "application/json"
        ],
        [
            "uri": "dino://console",
            "name": "Console Logs",
            "description": "Recent console log, warning, and error messages from the active tab",
            "mimeType": "application/json"
        ],
        [
            "uri": "dino://network",
            "name": "Network Activity",
            "description": "Recent HTTP and XHR network requests in the active tab",
            "mimeType": "application/json"
        ],
        [
            "uri": "dino://status",
            "name": "Dino Engine Status",
            "description": "Dino browser engine and daemon health status and capabilities",
            "mimeType": "application/json"
        ]
    ]

    // MARK: - MCP Prompts Manifest
    static let promptsManifest: [[String: Any]] = [
        [
            "name": "dino_browser_task",
            "description": "Instruct an AI agent on how to use Dino's token-efficient driver to navigate and complete web automation tasks",
            "arguments": [
                [
                    "name": "task",
                    "description": "Goal or description of what to perform in the browser",
                    "required": true
                ]
            ]
        ]
    ]
}
