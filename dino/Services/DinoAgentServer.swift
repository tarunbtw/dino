//
//  DinoAgentServer.swift
//  dino
//
//  Created by tarun on 12/10/26.
//

import Foundation
import Network
import AppKit
import Combine
import WebKit
import CryptoKit

/// Embedded lightweight local API server for Dino using Apple's native Network.framework.
/// Binds strictly to 127.0.0.1:9222 with zero third-party dependencies, 0% idle CPU, and automatic socket cleanup.
@MainActor
final class DinoAgentServer: ObservableObject {
    static let shared = DinoAgentServer()

    nonisolated static var defaultPort: UInt16 {
        if let envStr = ProcessInfo.processInfo.environment["DINO_AGENT_PORT"],
           let p = UInt16(envStr) {
            return p
        }
        return 9222
    }

    /// Tests whether a local loopback TCP port is available for binding.
    nonisolated static func isPortAvailable(_ port: UInt16) -> Bool {
        // 1. Attempt TCP connect. If connection succeeds, another listener is actively bound.
        let connFd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        if connFd >= 0 {
            defer { Darwin.close(connFd) }
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)

            let connRes = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.connect(connFd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if connRes == 0 {
                return false
            }
        }

        // 2. Attempt bind strictly without SO_REUSEADDR/SO_REUSEPORT
        let bindFd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard bindFd >= 0 else { return false }
        defer { Darwin.close(bindFd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(bindFd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bindRes == 0
    }

    /// Scans loopback ports starting from `start` to allocate a collision-free endpoint for headless workers.
    nonisolated static func findAvailablePort(startingAt start: UInt16 = 9222, maxAttempts: UInt16 = 100) -> UInt16 {
        for p in start..<(start + maxAttempts) {
            if isPortAvailable(p) {
                return p
            }
        }
        return start
    }

    /// Constant-time string comparison to prevent timing attacks on bearer token authentication.
    nonisolated static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let digestA = SHA256.hash(data: Data(a.utf8))
        let digestB = SHA256.hash(data: Data(b.utf8))
        return digestA == digestB
    }

    /// Validates request Origin header to prevent DNS rebinding and cross-site exfiltration attacks.
    nonisolated static func isAllowedOrigin(_ origin: String?) -> Bool {
        guard let origin = origin, !origin.isEmpty else {
            // Local CLI, curl, Node.js, Python, or MCP servers emit no Origin header
            return true
        }
        if origin.contains("\r") || origin.contains("\n") {
            return false
        }
        guard let components = URLComponents(string: origin),
              let scheme = components.scheme?.lowercased() else {
            return false
        }
        if scheme == "chrome-extension" || scheme == "dino" {
            return components.host?.isEmpty == false
        }
        guard scheme == "http" || scheme == "https",
              let host = components.host?.lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    /// Checks if a file path points to sensitive OS or user credentials (SSH keys, Dino tokens, Keychains, system passwd, cloud secrets).
    nonisolated static func isSensitivePath(_ path: String) -> Bool {
        let expanded = DinoVersion.expandingTilde(in: path)
        let rawLower = expanded.lowercased()
        let canonicalURL = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardized
        let canonicalLower = canonicalURL.path.lowercased()
        let pathsToCheck = [rawLower, canonicalLower]

        // 1. Block sensitive OS system directories
        let blockedSystemPrefixes = [
            "/etc", "/private/etc",
            "/var/root", "/private/var/root",
            "/system", "/usr", "/bin", "/sbin"
        ]
        for p in pathsToCheck {
            for prefix in blockedSystemPrefixes {
                if p == prefix || p.hasPrefix(prefix + "/") {
                    return true
                }
            }
        }

        // 2. Block sensitive user credential and dotfile directories
        let sensitiveDirTokens = [
            "/.ssh", "/.dino", "/.aws", "/.azure", "/.config/gcloud",
            "/.gnupg", "/.kube", "/.cursor", "/.codeium",
            "/library/keychains", "/keychains",
            "/library/application support/dino",
            "/library/application support/claude"
        ]
        for p in pathsToCheck {
            if sensitiveDirTokens.contains(where: { p.contains($0) }) {
                return true
            }
        }

        // 3. Block sensitive filenames and credential dotfiles anywhere
        let sensitiveFileNames: Set<String> = [
            "passwd", "shadow", "master.passwd", "sudoers",
            "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa",
            "known_hosts", "authorized_keys",
            "agent_vault.json", "session.json",
            ".env", ".gitconfig", ".netrc", ".dockercfg"
        ]
        let lastComponent = canonicalURL.lastPathComponent.lowercased()
        if sensitiveFileNames.contains(lastComponent) || lastComponent.hasPrefix(".env.") || lastComponent.hasSuffix(".passwd") {
            return true
        }

        return false
    }

    @Published private(set) var isRunning: Bool = false
    @Published private(set) var port: UInt16 = DinoAgentServer.defaultPort
    @Published var requestCount: Int = 0

    /// Secure local authentication token loaded from ~/.dino/agent-token or DINO_TOKEN environment variable.
    let token: String = DinoAgentServer.loadOrCreateAgentToken()

    private weak var explicitStore: BrowserStore?

    var store: BrowserStore? {
        get { explicitStore ?? AppWindowCoordinator.shared.activeStore }
        set { explicitStore = newValue }
    }

    private var listener: NWListener?
    nonisolated let serverQueue = DispatchQueue(label: "dino.agent.server", qos: .userInitiated)
    nonisolated private let eventBroadcaster = EventStreamBroadcaster()
    nonisolated private let connectionLock = NSLock()
    nonisolated(unsafe) private var activeConnections: [ObjectIdentifier: DinoConnection] = [:]

    nonisolated func registerConnection(_ connection: DinoConnection) {
        let id = ObjectIdentifier(connection)
        connectionLock.lock()
        activeConnections[id] = connection
        connectionLock.unlock()

        connection.setOnClose { [weak self] in
            guard let self = self else { return }
            self.connectionLock.lock()
            self.activeConnections.removeValue(forKey: id)
            self.connectionLock.unlock()
        }
    }

    nonisolated private func closeAllConnections() {
        connectionLock.lock()
        let conns = Array(activeConnections.values)
        activeConnections.removeAll()
        connectionLock.unlock()

        for conn in conns {
            conn.close()
        }
    }

    /// Process activity assertion to ensure macOS App Nap and timer coalescing are disabled during agent server operations
    private var activityToken: NSObjectProtocol? = {
        ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
            reason: "Dino Agent Server Automation"
        )
    }()

    // MARK: - Security Model, Policy, Allowlist & Audit
    struct SecurityAuditEntry: Codable {
        let timestamp: Double
        let type: String
        let message: String
        let origin: String?
        let isBlocked: Bool
    }

    struct PendingApprovalItem: Codable {
        let id: String
        let type: String
        let target: String
        let timestamp: Double
    }

    @Published var policyMode: String = "permissive" // "permissive", "strict", "ask"
    @Published var allowedDomains: [String] = []
    @Published var securityAuditLog: [SecurityAuditEntry] = []
    @Published var pendingApprovals: [PendingApprovalItem] = []

    func recordSecurityAudit(type: String, message: String, origin: String? = nil, isBlocked: Bool = false) {
        let entry = SecurityAuditEntry(
            timestamp: Date().timeIntervalSince1970 * 1000.0,
            type: type,
            message: message,
            origin: origin,
            isBlocked: isBlocked
        )
        securityAuditLog.append(entry)
        if securityAuditLog.count > 1000 {
            securityAuditLog.removeFirst(100)
        }
    }

    func isDomainAllowed(_ domain: String) -> Bool {
        if policyMode == "permissive" { return true }
        guard !allowedDomains.isEmpty else { return false }
        let lDomain = domain.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for allowed in allowedDomains {
            let lAllowed = allowed.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if lAllowed == lDomain { return true }
            if lAllowed.hasPrefix("*.") {
                let suffix = String(lAllowed.dropFirst(2))
                if lDomain == suffix || lDomain.hasSuffix("." + suffix) {
                    return true
                }
            }
        }
        return false
    }

    private init() {}

    /// Loads an existing agent token from ~/.dino/agent-token or generates a new cryptographically secure token.
    nonisolated static func loadOrCreateAgentToken() -> String {
        if let envToken = ProcessInfo.processInfo.environment["DINO_TOKEN"], !envToken.isEmpty {
            return envToken.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let fileManager = FileManager.default
        let homeDir = DinoVersion.homeDirectoryURL
        let dinoDir = homeDir.appendingPathComponent(".dino", isDirectory: true)
        let tokenFile = dinoDir.appendingPathComponent("agent-token")

        if let existing = try? String(contentsOf: tokenFile, encoding: .utf8) {
            let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }

        try? fileManager.createDirectory(at: dinoDir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: 0o700
        ])

        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

        let data = Data(token.utf8)
        fileManager.createFile(atPath: tokenFile.path, contents: data, attributes: [
            .posixPermissions: 0o600
        ])
        return token
    }

    private var isStarting: Bool = false
    private var startupPortLockFd: Int32 = -1

    /// Starts the local agent server (default: DINO_AGENT_PORT or 9222).
    @MainActor
    func start(port: UInt16? = nil, store: BrowserStore? = nil, retryAttempt: Int = 0) {
        if let store = store {
            self.store = store
        }
        guard !isRunning, !isStarting, listener == nil else { return }
        isStarting = true

        let hasEnvPort = (ProcessInfo.processInfo.environment["DINO_AGENT_PORT"]?.isEmpty == false)
        let isExplicitPort = (port != nil) || hasEnvPort

        if startupPortLockFd < 0 {
            startupPortLockFd = DinoCLIManager.acquireFileLock("port.lock")
        }

        let claimedWorkerPorts = Set(DinoCLIManager.getRunningWorkers().map(\.port))
        let targetPort: UInt16
        if let explicit = port ?? (hasEnvPort ? Self.defaultPort : nil) {
            guard Self.isPortAvailable(explicit) && !claimedWorkerPorts.contains(explicit) else {
                print("[dino] Explicit port \(explicit) is already in use.")
                isStarting = false
                DinoCLIManager.releaseFileLock(&startupPortLockFd)
                if DinoHeadlessManager.isHeadless {
                    DinoCLIManager.cleanupOnExit()
                    exit(1)
                }
                return
            }
            targetPort = explicit
        } else {
            let preferred = Self.defaultPort
            if retryAttempt == 0 && !claimedWorkerPorts.contains(preferred) && Self.isPortAvailable(preferred) {
                targetPort = preferred
            } else {
                let startScan = UInt16(min(65000, Int(9223) + retryAttempt))
                var candidate = startScan
                while candidate < startScan &+ 100 {
                    if !claimedWorkerPorts.contains(candidate) && Self.isPortAvailable(candidate) {
                        break
                    }
                    candidate &+= 1
                }
                targetPort = candidate
            }
        }
        self.port = targetPort

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.enableKeepalive = false
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.allowLocalEndpointReuse = false
            params.requiredInterfaceType = .loopback

            guard let endpointPort = NWEndpoint.Port(rawValue: self.port) else {
                print("[dino] Invalid agent port: \(self.port)")
                isStarting = false
                DinoCLIManager.releaseFileLock(&startupPortLockFd)
                if DinoHeadlessManager.isHeadless {
                    DinoCLIManager.cleanupOnExit()
                    exit(1)
                }
                return
            }

            let newListener = try NWListener(using: params, on: endpointPort)

            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self.isStarting = false
                        self.isRunning = true
                        if DinoHeadlessManager.isHeadless {
                            let pid = getpid()
                            let explicitSocket = DinoUnixSocketBridge.configuredSocketPath ?? ProcessInfo.processInfo.environment["DINO_SOCKET_PATH"]
                            let hasExplicitSocket = (explicitSocket?.isEmpty == false)
                            let workerSocket = hasExplicitSocket ? DinoUnixSocketBridge.resolvePath(explicitSocket!) : DinoCLIManager.workerSocketPath(for: pid)
                            DinoUnixSocketBridge.shared.start(port: self.port, token: self.token, socketPath: workerSocket)
                            if !hasExplicitSocket && DinoCLIManager.getRunningGUIPID() == nil {
                                let defaultSock = "\(DinoCLIManager.dinoDirectory)/dino.sock"
                                if defaultSock != workerSocket {
                                    DinoUnixSocketBridge.safeUnlinkSocket(defaultSock)
                                    symlink(workerSocket, defaultSock)
                                }
                            }
                            DinoCLIManager.recordWorker(
                                pid: pid,
                                port: self.port,
                                socketPath: workerSocket,
                                profile: DinoHeadlessManager.shared.profile.rawValue
                            )
                            print("[dino] Headless agent server listening on http://127.0.0.1:\(self.port) (Socket: \(workerSocket))")
                        } else {
                            DinoUnixSocketBridge.shared.start(port: self.port, token: self.token)
                            FileManager.default.createFile(
                                atPath: DinoCLIManager.guiPortFilePath,
                                contents: Data("\(self.port)\n".utf8),
                                attributes: [.posixPermissions: 0o600]
                            )
                            print("[dino] Agent server listening on http://127.0.0.1:\(self.port)")
                        }
                        DinoCLIManager.releaseFileLock(&self.startupPortLockFd)
                    case .failed(let error):
                        print("[dino] Agent server error: \(error)")
                        self.stop()
                        if !isExplicitPort && retryAttempt < 5 {
                            self.start(port: nil, store: self.store, retryAttempt: retryAttempt + 1)
                        } else if DinoHeadlessManager.isHeadless {
                            DinoCLIManager.cleanupOnExit()
                            exit(1)
                        }
                    case .cancelled:
                        self.isStarting = false
                        self.isRunning = false
                        DinoCLIManager.releaseFileLock(&self.startupPortLockFd)
                        print("[dino] Agent server stopped")
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                self.handleIncomingConnection(connection)
            }

            self.listener = newListener
            newListener.start(queue: serverQueue)
        } catch {
            isStarting = false
            DinoCLIManager.releaseFileLock(&startupPortLockFd)
            print("[dino] Listener error: \(error)")
            if DinoHeadlessManager.isHeadless {
                DinoCLIManager.cleanupOnExit()
                exit(1)
            }
        }
    }

    /// Validates a navigation or tab creation URL against scheme, sensitive path, and domain allowlist policies.
    func validateNavigationURL(_ url: URL, allowLocalFiles: Bool) -> (status: String, code: String, message: String)? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "javascript" {
            return ("400 Bad Request", "INVALID_URL_SCHEME", "javascript: URLs are not permitted in navigate. Use /evaluate instead.")
        }
        if scheme == "file" {
            let resolvedPath = url.standardizedFileURL.resolvingSymlinksInPath().path
            if DinoAgentServer.isSensitivePath(resolvedPath) || DinoAgentServer.isSensitivePath(url.path) {
                recordSecurityAudit(type: "sensitive_file_blocked", message: "Access to sensitive path blocked: \(resolvedPath)", isBlocked: true)
                return ("403 Forbidden", "ACCESS_DENIED", "Access to sensitive directory or credential file is blocked by Dino security policy.")
            }
            if !allowLocalFiles {
                return ("403 Forbidden", "FILE_URLS_DISABLED", "file:// URLs are disabled by default. Pass --allow-local-files (or allowLocalFiles: true) to navigate local files.")
            }
            if !FileManager.default.fileExists(atPath: resolvedPath) {
                return ("404 Not Found", "FILE_NOT_FOUND", "File not found at path '\(url.path)'")
            }
        }
        if let host = url.host, !host.isEmpty, !isDomainAllowed(host) {
            recordSecurityAudit(type: "navigation_blocked", message: "Navigation to domain '\(host)' blocked by policy (\(policyMode))", isBlocked: true)
            return ("403 Forbidden", "DOMAIN_NOT_ALLOWED", "Navigation to domain '\(host)' is blocked by Dino security policy (\(policyMode)).")
        }
        return nil
    }

    /// Stops the server and cleanly releases all sockets and connections.
    func stop() {
        isStarting = false
        isRunning = false
        DinoCLIManager.releaseFileLock(&startupPortLockFd)
        if DinoHeadlessManager.isHeadless {
            let defaultSock = "\(DinoCLIManager.dinoDirectory)/dino.sock"
            let expectedTarget = DinoUnixSocketBridge.configuredSocketPath ?? DinoCLIManager.workerSocketPath(for: getpid())
            if let linkDest = try? FileManager.default.destinationOfSymbolicLink(atPath: defaultSock),
               linkDest == expectedTarget {
                try? FileManager.default.removeItem(atPath: defaultSock)
            }
        }
        DinoUnixSocketBridge.shared.stop()
        eventBroadcaster.closeAll()
        DinoCDPSessionManager.shared.closeAllSessions()
        closeAllConnections()

        listener?.cancel()
        listener = nil
    }

    /// Serializes a uniform error payload via JSONSerialization with appropriate HTTP status code.
    nonisolated func sendError(
        connection: DinoConnection,
        status: String = "400 Bad Request",
        code: String,
        message: String,
        extra: [String: Any] = [:],
        origin: String? = nil
    ) {
        var payload: [String: Any] = [
            "success": false,
            "code": code,
            "error": message
        ]
        for (k, v) in extra {
            payload[k] = v
        }
        sendJSON(connection: connection, status: status, object: payload, origin: origin)
    }

    /// Unified tabId extractor across path params, JSON body fields (`tabId`/`id`/`tab`/`index`), and query params.
    func extractTabId(
        queryItem: (String) -> String?,
        bodyJSON: [String: Any]? = nil,
        pathTabId: String? = nil
    ) -> String? {
        if let p = pathTabId?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            return p
        }
        if let json = bodyJSON {
            for key in ["tabId", "id", "tab", "index"] {
                if let s = json[key] as? String {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                } else if let n = json[key] as? Int {
                    return String(n)
                }
            }
        }
        for key in ["tabId", "id", "tab", "index"] {
            if let s = queryItem(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return nil
    }

    func resolveTab(id: String?, hydrateIfCold: Bool = true) -> Tab? {
        let storesToSearch: [BrowserStore] = {
            if let explicitStore { return [explicitStore] }
            var list: [BrowserStore] = []
            if let active = AppWindowCoordinator.shared.activeStore { list.append(active) }
            for s in AppWindowCoordinator.shared.allStores where s !== list.first {
                list.append(s)
            }
            return list
        }()

        var tab: Tab? = nil
        if let id = id, !id.isEmpty {
            if let uuid = UUID(uuidString: id) {
                for s in storesToSearch {
                    if let found = s.tabs.first(where: { $0.id == uuid }) {
                        tab = found
                        break
                    }
                }
            } else if let idx = Int(id), let tabs = store?.tabs, !tabs.isEmpty {
                // Consistent 1-based index targeting matching CLI `dino tabs` output
                tab = (idx >= 1 && idx <= tabs.count) ? tabs[idx - 1] : nil
            } else {
                for s in storesToSearch {
                    if let found = s.tabs.first(where: { $0.id.uuidString.lowercased().hasPrefix(id.lowercased()) }) {
                        tab = found
                        break
                    }
                }
            }
        } else {
            tab = store?.activeTab
        }
        if hydrateIfCold, let t = tab, t.tier == .cold {
            t.hydrateToHot()
        }
        return tab
    }

    func requireTab(id: String? = nil, hydrateIfCold: Bool = true, connection: DinoConnection, origin: String?, errorMessage: String? = nil) -> Tab? {
        guard let tab = resolveTab(id: id, hydrateIfCold: hydrateIfCold) else {
            let msg: String
            let code: String
            if let errorMessage = errorMessage {
                msg = errorMessage
                code = "TAB_NOT_FOUND"
            } else if let id = id, !id.isEmpty {
                msg = "Tab not found with id '\(id)'"
                code = "TAB_NOT_FOUND"
            } else {
                msg = "No active tab"
                code = "NO_ACTIVE_TAB"
            }
            sendError(connection: connection, status: "404 Not Found", code: code, message: msg, origin: origin)
            return nil
        }
        return tab
    }

    nonisolated static func queryBool(_ name: String, from queryItem: (String) -> String?, default defaultValue: Bool = false) -> Bool {
        guard let val = queryItem(name) else { return defaultValue }
        return val == "true" || val == "1"
    }

    // MARK: - Server-Sent Events (SSE) Real-Time Telemetry & Event Streaming

    nonisolated func registerEventStream(connection: DinoConnection, origin: String?) {
        eventBroadcaster.register(connection: connection, origin: origin)
    }

    nonisolated func broadcastEvent(name: String, payload: [String: Any]) {
        eventBroadcaster.broadcast(name: name, payload: payload)
    }
}

/// Thread-safe registry and broadcaster for connected Server-Sent Events (SSE) clients.
nonisolated final class EventStreamBroadcaster: @unchecked Sendable {
    private var eventConnections = [ObjectIdentifier: DinoConnection]()
    private let eventLock = NSLock()

    func register(connection: DinoConnection, origin: String?) {
        var corsHeaders = ""
        if let origin = origin, !origin.isEmpty, DinoAgentServer.isAllowedOrigin(origin) {
            corsHeaders = """
            Access-Control-Allow-Origin: \(origin)\r
            Access-Control-Allow-Methods: GET, OPTIONS\r
            Access-Control-Allow-Headers: Authorization, Content-Type, X-Dino-Token\r\n
            """
        }
        let headers = """
        HTTP/1.1 200 OK\r
        Content-Type: text/event-stream; charset=utf-8\r
        Cache-Control: no-cache, no-transform\r
        Connection: keep-alive\r
        \(corsHeaders)\r\n
        : dino event stream connected\r\n\r\n
        """
        let headerData = Data(headers.utf8)
        connection.send(headerData) { [weak self] ok in
            guard let self = self, ok else {
                connection.close()
                return
            }
            self.add(connection)
        }
    }

    private func add(_ connection: DinoConnection) {
        eventLock.lock()
        let id = ObjectIdentifier(connection)
        eventConnections[id] = connection
        eventLock.unlock()

        connection.setOnClose { [weak self] in
            guard let self = self else { return }
            self.eventLock.lock()
            self.eventConnections.removeValue(forKey: id)
            self.eventLock.unlock()
        }
    }

    func broadcast(name: String, payload: [String: Any]) {
        var eventObj = payload
        if eventObj["timestamp"] == nil {
            eventObj["timestamp"] = Date().timeIntervalSince1970 * 1000.0
        }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: eventObj),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }
        let sseMessage = "event: \(name)\ndata: \(jsonString)\n\n"
        let sseData = Data(sseMessage.utf8)

        eventLock.lock()
        let connections = Array(eventConnections.values)
        eventLock.unlock()

        for conn in connections {
            conn.send(sseData) { [weak self] ok in
                if !ok {
                    self?.eventLock.lock()
                    self?.eventConnections.removeValue(forKey: ObjectIdentifier(conn))
                    self?.eventLock.unlock()
                    conn.close()
                }
            }
        }
    }

    var connectionCount: Int {
        eventLock.lock()
        defer { eventLock.unlock() }
        return eventConnections.count
    }

    func closeAll() {
        eventLock.lock()
        let conns = Array(eventConnections.values)
        eventConnections.removeAll()
        eventLock.unlock()

        for conn in conns {
            conn.close()
        }
    }
}
