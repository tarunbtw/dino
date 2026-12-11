//
//  DinoUnixSocketBridge.swift
//  dino
//
//  Created by tarun on 27/10/26.
//

import Foundation
import Darwin

/// High-performance local IPC bridge listening on a POSIX Unix Domain Socket (`~/.dino/dino.sock`).
/// Provides sub-millisecond local communication for developer CLI tools and SDKs (npm/pip)
/// with strict 0600 file permissions and automatic bearer token injection for same-user processes.
nonisolated final class DinoUnixSocketBridge: @unchecked Sendable {
    static let shared = DinoUnixSocketBridge()

    private var serverFd: Int32 = -1
    private var isRunning: Bool = false
    private let stateLock = NSLock()
    private let queue = DispatchQueue(label: "dino.ipc.unixsocket", qos: .userInitiated)
    private var source: DispatchSourceRead?
    private var targetPort: UInt16 = 9222
    private var authToken: String = ""

    private(set) var lastError: String? = nil
    private static let pathLock = NSLock()
    private static var _configuredSocketPath: String? = nil
    static var configuredSocketPath: String? {
        get {
            pathLock.lock()
            defer { pathLock.unlock() }
            return _configuredSocketPath
        }
        set {
            pathLock.lock()
            _configuredSocketPath = newValue
            pathLock.unlock()
        }
    }
    private var boundSocketPath: String? = nil

    /// Returns true if the AF_UNIX domain socket is currently bound and listening.
    var isListening: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isRunning && serverFd >= 0
    }

    static var defaultSocketPath: String {
        if let custom = configuredSocketPath, !custom.isEmpty {
            return resolvePath(custom)
        }
        if let envPath = ProcessInfo.processInfo.environment["DINO_SOCKET_PATH"], !envPath.isEmpty {
            return resolvePath(envPath)
        }
        return resolvePath("~/.dino/dino.sock")
    }

    static func resolvePath(_ raw: String) -> String {
        let expanded = (raw as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return expanded
        }
        let cwd = FileManager.default.currentDirectoryPath
        return (cwd as NSString).appendingPathComponent(expanded)
    }

    /// Checks if a socket path is within approved directories (~/.dino or temporary directories) and not a sensitive OS file.
    static func isSafeSocketPath(_ raw: String) -> Bool {
        let expanded = resolvePath(raw)
        let dinoDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dino").resolvingSymlinksInPath().standardizedFileURL.path
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalURL = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL
        let canonical = canonicalURL.path
        if canonical.hasPrefix(dinoDir + "/") {
            return canonicalURL.pathExtension.lowercased() == "sock"
        }
        if canonical.hasPrefix(tmpDir + "/") || canonical.hasPrefix("/tmp/dino-") || canonical.hasPrefix("/private/tmp/dino-") {
            return !DinoAgentServer.isSensitivePath(canonical)
        }
        return false
    }

    /// Checks if the parent directory of a path lives inside ~/.dino or temp directories without following the leaf symlink.
    private static func isSafeParentDirectory(_ path: String) -> Bool {
        let dinoDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dino").resolvingSymlinksInPath().standardizedFileURL.path
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let parentCanonical = URL(fileURLWithPath: path).deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        return parentCanonical == dinoDir ||
            parentCanonical.hasPrefix(dinoDir + "/") ||
            parentCanonical == tmpDir ||
            parentCanonical.hasPrefix(tmpDir + "/") ||
            parentCanonical.hasPrefix("/tmp/") ||
            parentCanonical == "/tmp" ||
            parentCanonical.hasPrefix("/private/tmp/") ||
            parentCanonical == "/private/tmp"
    }

    /// Safely unlinks a path ONLY if it is an existing UNIX domain socket (`S_IFSOCK`)
    /// or a symlink inside approved socket directories (`S_IFLNK`).
    static func safeUnlinkSocket(_ path: String) {
        var statBuf = stat()
        if lstat(path, &statBuf) == 0 {
            let fileType = statBuf.st_mode & S_IFMT
            if fileType == S_IFSOCK {
                unlink(path)
                return
            }
            if fileType == S_IFLNK && isSafeParentDirectory(path) {
                unlink(path)
                return
            }
            print("[dino] Refusing to unlink non-socket inode at: \(path)")
        }
    }

    private init() {}

    func start(port: UInt16, token: String, socketPath: String? = nil) {
        if let socketPath = socketPath, !socketPath.isEmpty {
            if Self.isSafeSocketPath(socketPath) {
                Self.configuredSocketPath = socketPath
            } else {
                print("[dino] Warning: Ignoring unsafe socket path: \(socketPath)")
            }
        }
        queue.async { [weak self] in
            self?.startSync(port: port, token: token)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopSync()
        }
    }

    /// Unbinds and closes the unix domain socket, unlinking the socket file from disk.
    func unbind(completion: (@Sendable (Bool) -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self = self else {
                completion?(false)
                return
            }
            self.stopSync()
            Self.configuredSocketPath = nil
            completion?(true)
        }
    }

    /// Rebinds the unix domain socket to a new path (or restarts on existing path) dynamically at runtime.
    func rebind(newPath: String? = nil, completion: (@Sendable (Bool, String?) -> Void)? = nil) {
        if let newPath = newPath, !newPath.isEmpty {
            guard Self.isSafeSocketPath(newPath) else {
                completion?(false, "Disallowed socket path: must reside within ~/.dino or temporary directory")
                return
            }
        }
        queue.async { [weak self] in
            guard let self = self else {
                completion?(false, "bridge deallocated")
                return
            }
            self.stopSync()
            if let newPath = newPath, !newPath.isEmpty {
                Self.configuredSocketPath = newPath
            }
            self.stateLock.lock()
            let p = self.targetPort
            let tok = self.authToken
            self.stateLock.unlock()
            self.startSync(port: p, token: tok)
            let active = self.isListening
            self.stateLock.lock()
            let err = self.lastError
            self.stateLock.unlock()
            completion?(active, err)
        }
    }

    private func startSync(port: UInt16, token: String) {
        stateLock.lock()
        guard !isRunning else {
            stateLock.unlock()
            return
        }
        self.targetPort = port
        self.authToken = token
        stateLock.unlock()

        let socketPath = Self.defaultSocketPath
        let parentDir = (socketPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: parentDir, withIntermediateDirectories: true, attributes: [
            .posixPermissions: 0o700
        ])

        // Clean up any stale socket file
        Self.safeUnlinkSocket(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            let err = errno
            let errStr = String(cString: strerror(err))
            print("[dino] Failed to create UNIX socket: \(err) (\(errStr))")
            stateLock.lock()
            lastError = "socket failed: \(err) (\(errStr))"
            stateLock.unlock()
            return
        }

        // Set non-blocking
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        let pathUTF8Count = socketPath.utf8.count
        guard pathUTF8Count <= maxPathLen else {
            print("[dino] UNIX socket path exceeds \(maxPathLen) bytes: \(socketPath)")
            stateLock.lock()
            lastError = "socket path exceeds \(maxPathLen) bytes"
            stateLock.unlock()
            Darwin.close(fd)
            return
        }
        socketPath.withCString { cstr in
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                let raw = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
                memset(raw, 0, maxPathLen + 1)
                strncpy(raw, cstr, maxPathLen)
            }
        }
        let sunOffset = 2
        let sunLen = UInt8(sunOffset + pathUTF8Count)
        addr.sun_len = sunLen

        var bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(sunLen))
            }
        }
        if bindRes != 0 {
            bindRes = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
        }

        guard bindRes == 0 else {
            let err = errno
            let errStr = String(cString: strerror(err))
            print("[dino] Failed to bind socket to \(socketPath): \(err) (\(errStr))")
            stateLock.lock()
            lastError = "bind failed: \(err) (\(errStr))"
            stateLock.unlock()
            Darwin.close(fd)
            return
        }

        // Enforce 0600 permissions so only the current user can access the socket
        chmod(socketPath, 0o600)

        guard Darwin.listen(fd, 64) == 0 else {
            let err = errno
            let errStr = String(cString: strerror(err))
            print("[dino] Failed to listen on socket: \(err) (\(errStr))")
            stateLock.lock()
            lastError = "listen failed: \(err) (\(errStr))"
            stateLock.unlock()
            Darwin.close(fd)
            Self.safeUnlinkSocket(socketPath)
            return
        }

        stateLock.lock()
        self.serverFd = fd
        self.isRunning = true
        self.boundSocketPath = socketPath
        self.lastError = nil
        stateLock.unlock()

        let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        readSource.setEventHandler { [weak self] in
            self?.acceptIncomingConnections()
        }
        readSource.setCancelHandler {
            Darwin.close(fd)
        }
        self.source = readSource
        readSource.resume()

        print("[dino] IPC socket ready at: \(socketPath)")
    }

    private func stopSync() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        isRunning = false
        serverFd = -1
        let pathToUnlink = boundSocketPath ?? Self.defaultSocketPath
        boundSocketPath = nil
        stateLock.unlock()

        source?.cancel()
        source = nil
        Self.safeUnlinkSocket(pathToUnlink)
        print("[dino] IPC socket closed")
    }

    private func acceptIncomingConnections() {
        while isRunning {
            var clientAddr = sockaddr_storage()
            var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.accept(serverFd, saPtr, &clientLen)
                }
            }
            if clientFd < 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN {
                    break
                }
                break
            }

            DispatchQueue.main.async {
                DinoHeadlessManager.shared.recordActivity()
            }

            // Dispatch handling of this connection
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(clientFd: clientFd)
            }
        }
    }

    private func handleClient(clientFd: Int32) {
        var handedOff = false
        defer {
            if !handedOff {
                Darwin.close(clientFd)
            }
        }

        // Keep O_NONBLOCK enabled on clientFd and drive reads via poll() + bounded deadline to avoid CPU spin.
        let flags = fcntl(clientFd, F_GETFL, 0)
        if (flags & O_NONBLOCK) == 0 {
            _ = fcntl(clientFd, F_SETFL, flags | O_NONBLOCK)
        }

        var sockBufSize: Int32 = 1024 * 1024
        setsockopt(clientFd, SOL_SOCKET, SO_SNDBUF, &sockBufSize, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(clientFd, SOL_SOCKET, SO_RCVBUF, &sockBufSize, socklen_t(MemoryLayout<Int32>.size))

        var buffer = [UInt8](repeating: 0, count: 65536)
        var requestData = Data()
        let deadline = Date().addingTimeInterval(15.0)

        readLoop: while true {
            let remainingMs = Int32(max(1, Int(deadline.timeIntervalSinceNow * 1000.0)))
            guard deadline.timeIntervalSinceNow > 0 else { break }

            var pfd = pollfd(fd: clientFd, events: Int16(POLLIN), revents: 0)
            let pollRes = Darwin.poll(&pfd, 1, remainingMs)
            if pollRes == 0 {
                break
            }
            if pollRes < 0 {
                if errno == EINTR { continue }
                break
            }

            while true {
                let n = Darwin.read(clientFd, &buffer, buffer.count)
                if n > 0 {
                    requestData.append(buffer, count: n)
                    if requestData.count > HTTPRequestParser.maxBodyBytes + 65536 {
                        break readLoop
                    }
                    if let headerEndRange = requestData.range(of: Data("\r\n\r\n".utf8)) {
                        let headerData = requestData.subdata(in: 0..<headerEndRange.lowerBound)
                        let bodyCount = requestData.count - headerEndRange.upperBound
                        var expectedContentLength = 0
                        if let headerStr = String(data: headerData, encoding: .utf8) {
                            for line in headerStr.components(separatedBy: "\r\n") {
                                let lower = line.lowercased()
                                if lower.hasPrefix("content-length:") {
                                    let valStr = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                                    expectedContentLength = max(0, Int(valStr) ?? 0)
                                    break
                                }
                            }
                        }
                        if bodyCount >= expectedContentLength {
                            break readLoop
                        }
                    }
                } else if n == 0 {
                    break readLoop
                } else {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        break // Wait for next poll() POLLIN readiness
                    }
                    break readLoop
                }
            }
        }

        guard !requestData.isEmpty else { return }

        stateLock.lock()
        let tokenSnapshot = authToken
        stateLock.unlock()

        // Inject bearer token ONLY after inspecting the HTTP header block (never scanning JSON/binary body bytes)
        var finalRequest = requestData
        if let headerEndRange = requestData.range(of: Data("\r\n\r\n".utf8)),
           let headerString = String(data: requestData.subdata(in: 0..<headerEndRange.lowerBound), encoding: .utf8) {
            let hasAuthHeader = headerString.components(separatedBy: "\r\n").dropFirst().contains { line in
                line.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("authorization:")
            }
            if !hasAuthHeader, let firstLineEnd = requestData.range(of: Data("\r\n".utf8)) {
                let firstLine = requestData.subdata(in: 0..<firstLineEnd.upperBound)
                let rest = requestData.subdata(in: firstLineEnd.upperBound..<requestData.count)
                let authHeader = "Authorization: Bearer \(tokenSnapshot)\r\n"
                var modified = Data()
                modified.append(firstLine)
                modified.append(Data(authHeader.utf8))
                modified.append(rest)
                finalRequest = modified
            }
        }

        // Dispatch straight into DinoAgentServer in-process without a loopback TCP proxy hop.
        handedOff = true
        let reqCopy = finalRequest
        Task { @MainActor in
            DinoAgentServer.shared.handleUnixSocketRequest(data: reqCopy, clientFd: clientFd)
        }
    }
}
