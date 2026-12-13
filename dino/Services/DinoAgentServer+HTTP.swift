//
//  DinoAgentServer+HTTP.swift
//  dino
//

import Foundation
import Network
import Darwin

/// Transport-agnostic client connection wrapping either NWConnection (TCP loopback) or a POSIX fd (AF_UNIX IPC).
nonisolated final class DinoConnection: @unchecked Sendable {
    private enum Kind {
        case network(NWConnection)
        case posix(fd: Int32)
    }

    private let kind: Kind
    private let posixWriteQueue: DispatchQueue?
    private let lock = NSLock()
    private var isClosed = false
    private var _suppressBody = false
    private var closeHandlers: [@Sendable () -> Void] = []

    var suppressBody: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _suppressBody
    }

    func setSuppressBody(_ suppress: Bool) {
        lock.lock()
        _suppressBody = suppress
        lock.unlock()
    }

    init(nwConnection: NWConnection) {
        self.kind = .network(nwConnection)
        self.posixWriteQueue = nil
        nwConnection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                self?.notifyClosed()
            } else if case .failed = state {
                self?.notifyClosed()
            }
        }
    }

    init(unixFd: Int32) {
        self.kind = .posix(fd: unixFd)
        self.posixWriteQueue = DispatchQueue(label: "dino.ipc.fdwrite.\(unixFd)", qos: .userInitiated)
    }

    var nwConnection: NWConnection? {
        if case .network(let conn) = kind { return conn }
        return nil
    }

    var isReady: Bool {
        lock.lock()
        let closed = isClosed
        lock.unlock()
        if closed { return false }
        if case .network(let conn) = kind {
            return conn.state == .ready
        }
        return true
    }

    func setOnClose(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        let alreadyClosed = isClosed
        if !alreadyClosed {
            closeHandlers.append(handler)
        }
        lock.unlock()
        if alreadyClosed {
            handler()
        }
    }

    private func notifyClosed() {
        lock.lock()
        guard !isClosed else {
            lock.unlock()
            return
        }
        isClosed = true
        let handlers = closeHandlers
        closeHandlers.removeAll()
        lock.unlock()
        for handler in handlers { handler() }
    }

    func send(_ data: Data, closeAfter: Bool = false, completion: (@Sendable (Bool) -> Void)? = nil) {
        switch kind {
        case .network(let conn):
            conn.send(content: data, completion: .contentProcessed { [weak self] error in
                let ok = (error == nil)
                if closeAfter || !ok {
                    conn.cancel()
                    self?.notifyClosed()
                }
                completion?(ok)
            })

        case .posix(let fd):
            let writeQueue = posixWriteQueue ?? DispatchQueue.global(qos: .userInitiated)
            writeQueue.async { [weak self] in
                guard let self = self else {
                    completion?(false)
                    return
                }
                self.lock.lock()
                let closed = self.isClosed
                self.lock.unlock()
                guard !closed else {
                    completion?(false)
                    return
                }

                let ok = Self.writeAll(data, to: fd)
                if closeAfter || !ok {
                    self.close()
                }
                completion?(ok)
            }
        }
    }

    func close() {
        lock.lock()
        guard !isClosed else {
            lock.unlock()
            return
        }
        isClosed = true
        let handlers = closeHandlers
        closeHandlers.removeAll()
        lock.unlock()

        switch kind {
        case .network(let conn):
            conn.cancel()
        case .posix(let fd):
            Darwin.close(fd)
        }
        for handler in handlers { handler() }
    }

    private static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        return data.withUnsafeBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else { return true }
            var written = 0
            let deadline = Date().addingTimeInterval(15.0)
            while written < data.count {
                let n = Darwin.write(fd, base + written, data.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        let remainingMs = Int32(max(1, Int(deadline.timeIntervalSinceNow * 1000.0)))
                        guard deadline.timeIntervalSinceNow > 0 else { return false }
                        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                        let pollRes = Darwin.poll(&pfd, 1, remainingMs)
                        if pollRes <= 0 {
                            if pollRes < 0 && errno == EINTR { continue }
                            return false
                        }
                        if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                            return false
                        }
                        continue
                    }
                    return false
                } else {
                    return false
                }
            }
            return true
        }
    }
}

/// Pure, bounded HTTP/1.1 request parser shared by TCP and AF_UNIX transports.
nonisolated enum HTTPRequestParser {
    static let maxBodyBytes = 16 * 1024 * 1024

    struct ParsedRequest: Sendable {
        let method: String
        let path: String
        let queryString: String
        let headers: [String: String]
        let bodyData: Data?
    }

    enum ParseError: Error, Equatable {
        case malformedRequest
        case invalidUTF8Headers
        case emptyRequest
        case malformedRequestLine
        case invalidContentLength
        case duplicateContentLength
        case incompleteBody
        case chunkedUnsupported
        case payloadTooLarge
        case invalidHost(String)

        var httpStatus: String {
            switch self {
            case .payloadTooLarge: return "413 Payload Too Large"
            case .chunkedUnsupported: return "501 Not Implemented"
            default: return "400 Bad Request"
            }
        }

        var errorJSON: String {
            switch self {
            case .malformedRequest:
                return "{\"error\":\"Malformed HTTP request\",\"code\":\"MALFORMED_REQUEST\",\"success\":false}"
            case .invalidUTF8Headers:
                return "{\"error\":\"Invalid UTF-8 in headers\",\"code\":\"INVALID_HEADERS\",\"success\":false}"
            case .emptyRequest:
                return "{\"error\":\"Empty request\",\"code\":\"EMPTY_REQUEST\",\"success\":false}"
            case .malformedRequestLine:
                return "{\"error\":\"Malformed HTTP request line\",\"code\":\"MALFORMED_REQUEST_LINE\",\"success\":false}"
            case .invalidContentLength:
                return "{\"error\":\"Invalid Content-Length header\",\"code\":\"INVALID_CONTENT_LENGTH\",\"success\":false}"
            case .duplicateContentLength:
                return "{\"error\":\"Conflicting or duplicate Content-Length header\",\"code\":\"DUPLICATE_CONTENT_LENGTH\",\"success\":false}"
            case .incompleteBody:
                return "{\"error\":\"Request body truncated before Content-Length bytes received\",\"code\":\"INCOMPLETE_BODY\",\"success\":false}"
            case .chunkedUnsupported:
                return "{\"error\":\"Chunked Transfer-Encoding is not implemented\",\"code\":\"CHUNKED_NOT_SUPPORTED\",\"success\":false}"
            case .payloadTooLarge:
                return "{\"error\":\"Request payload exceeds 16 MB limit\",\"code\":\"PAYLOAD_TOO_LARGE\",\"success\":false}"
            case .invalidHost(let host):
                let obj: [String: Any] = ["error": "Invalid Host header: '\(host)'", "code": "INVALID_HOST", "success": false]
                if let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) {
                    return s
                }
                return "{\"error\":\"Invalid Host header\",\"code\":\"INVALID_HOST\",\"success\":false}"
            }
        }
    }

    enum FramingState: Equatable {
        case incomplete
        case complete
        case error(ParseError)
    }

    private static let headerSeparator = Data("\r\n\r\n".utf8)

    private static func validateContentHeaders(in headerLines: [String]) -> Result<Int, ParseError> {
        var expectedContentLength = 0
        var seenContentLength = false
        for line in headerLines {
            let lower = line.lowercased()
            if lower.hasPrefix("transfer-encoding:") && lower.contains("chunked") {
                return .failure(.chunkedUnsupported)
            }
            if lower.hasPrefix("content-length:") {
                if seenContentLength {
                    return .failure(.duplicateContentLength)
                }
                seenContentLength = true
                let valStr = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                guard let parsed = Int(valStr), parsed >= 0 else {
                    return .failure(.invalidContentLength)
                }
                if parsed > maxBodyBytes {
                    return .failure(.payloadTooLarge)
                }
                expectedContentLength = parsed
            }
        }
        return .success(expectedContentLength)
    }

    static func scanFraming(in data: Data) -> FramingState {
        if data.count > maxBodyBytes + 65536 {
            return .error(.payloadTooLarge)
        }
        guard let headerEndRange = data.range(of: headerSeparator) else {
            return .incomplete
        }
        let headerData = data.subdata(in: 0..<headerEndRange.lowerBound)
        let bodyCount = data.count - headerEndRange.upperBound
        guard let headerStr = String(data: headerData, encoding: .utf8) else {
            return .complete
        }
        switch validateContentHeaders(in: headerStr.components(separatedBy: "\r\n")) {
        case .failure(let err):
            return .error(err)
        case .success(let expectedContentLength):
            return bodyCount >= expectedContentLength ? .complete : .incomplete
        }
    }

    static func expectedHTTPResponseBytes(in data: Data) -> Int? {
        guard let headerEndRange = data.range(of: headerSeparator) else { return nil }
        let headerData = data.subdata(in: 0..<headerEndRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }
        guard case .success(let cl) = validateContentHeaders(in: headerStr.components(separatedBy: "\r\n")),
              headerStr.lowercased().contains("content-length:") else {
            return nil
        }
        return headerEndRange.upperBound + cl
    }

    static func parse(_ data: Data) -> Result<ParsedRequest, ParseError> {
        if data.count > maxBodyBytes + 65536 {
            return .failure(.payloadTooLarge)
        }
        guard let headerEndRange = data.range(of: headerSeparator) else {
            return .failure(.malformedRequest)
        }

        let headerData = data.subdata(in: 0..<headerEndRange.lowerBound)
        let rawBodyData = headerEndRange.upperBound < data.count ? data.subdata(in: headerEndRange.upperBound..<data.count) : nil

        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .failure(.invalidUTF8Headers)
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .failure(.emptyRequest)
        }

        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            return .failure(.malformedRequestLine)
        }

        let method = parts[0].uppercased()
        let fullPath = parts[1]
        let path = fullPath.components(separatedBy: "?").first ?? fullPath
        let queryString = fullPath.contains("?") ? String(fullPath.split(separator: "?", maxSplits: 1).last ?? "") : ""

        let headerLines = Array(lines.dropFirst())
        let expectedContentLength: Int
        switch validateContentHeaders(in: headerLines) {
        case .failure(let err):
            return .failure(err)
        case .success(let cl):
            expectedContentLength = cl
        }

        var headers: [String: String] = [:]
        for line in headerLines {
            if line.isEmpty { break }
            guard let colonIdx = line.firstIndex(of: ":") else {
                return .failure(.malformedRequest)
            }
            let rawKey = line[..<colonIdx]
            let key = rawKey.trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty, !rawKey.contains(where: \.isWhitespace) else {
                return .failure(.malformedRequest)
            }
            let val = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        var bodyData = rawBodyData
        if headers["content-length"] != nil {
            if expectedContentLength == 0 {
                bodyData = nil
            } else {
                let actualCount = rawBodyData?.count ?? 0
                if actualCount < expectedContentLength {
                    return .failure(.incompleteBody)
                }
                if let rawBody = rawBodyData, rawBody.count > expectedContentLength {
                    bodyData = rawBody.prefix(expectedContentLength)
                }
            }
        }

        if let hostHeader = headers["host"]?.lowercased().trimmingCharacters(in: .whitespaces), !hostHeader.isEmpty {
            let hostClean = hostHeader.hasPrefix("[")
                ? (hostHeader.components(separatedBy: "]").first ?? "") + "]"
                : (hostHeader.components(separatedBy: ":").first ?? hostHeader)
            guard ["127.0.0.1", "localhost", "::1", "[::1]"].contains(hostClean) else {
                return .failure(.invalidHost(hostClean))
            }
        }

        return .success(ParsedRequest(method: method, path: path, queryString: queryString, headers: headers, bodyData: bodyData))
    }
}

extension DinoAgentServer {

    // MARK: - HTTP Request Handling (Runs on serverQueue or Unix IPC worker)

    nonisolated func handleIncomingConnection(_ nwConnection: NWConnection) {
        DispatchQueue.main.async {
            DinoHeadlessManager.shared.recordActivity()
        }
        // Enforce loopback check on incoming peer endpoint to prevent interface leakage
        if case .hostPort(let host, _) = nwConnection.endpoint {
            let hostStr = "\(host)"
            if hostStr != "127.0.0.1" && hostStr != "::1" && hostStr != "localhost" {
                print("[dino] Rejecting non-loopback connection from: \(hostStr)")
                nwConnection.cancel()
                return
            }
        }

        let wrapped = DinoConnection(nwConnection: nwConnection)
        registerConnection(wrapped)
        nwConnection.start(queue: serverQueue)
        self.receiveRequest(nwConnection: nwConnection, wrapped: wrapped, accumulatedData: Data())
    }

    /// Processes a complete HTTP request received directly over AF_UNIX IPC without a loopback TCP proxy hop.
    nonisolated func handleUnixSocketRequest(data: Data, clientFd: Int32) {
        let connection = DinoConnection(unixFd: clientFd)
        registerConnection(connection)
        processRequest(data: data, connection: connection)
    }

    nonisolated private func receiveRequest(nwConnection: NWConnection, wrapped: DinoConnection, accumulatedData: Data) {
        nwConnection.receive(minimumIncompleteLength: 1, maximumLength: 1048576) { [weak self] data, _, _, error in
            guard let self = self else {
                wrapped.close()
                return
            }
            if error != nil {
                wrapped.close()
                return
            }
            guard let data = data, !data.isEmpty else {
                if !accumulatedData.isEmpty {
                    self.processRequest(data: accumulatedData, connection: wrapped)
                } else {
                    wrapped.close()
                }
                return
            }

            var current = accumulatedData
            current.append(data)

            switch HTTPRequestParser.scanFraming(in: current) {
            case .error(let err):
                self.sendResponse(connection: wrapped, status: err.httpStatus, body: err.errorJSON)
            case .incomplete:
                self.receiveRequest(nwConnection: nwConnection, wrapped: wrapped, accumulatedData: current)
            case .complete:
                self.processRequest(data: current, connection: wrapped)
            }
        }
    }

    nonisolated func processRequest(data: Data, connection: DinoConnection) {
        switch HTTPRequestParser.parse(data) {
        case .failure(let err):
            sendResponse(connection: connection, status: err.httpStatus, body: err.errorJSON)
        case .success(let req):
            if req.method == "HEAD" {
                connection.setSuppressBody(true)
            }
            Task { @MainActor in
                self.requestCount += 1
                await self.routeRequest(
                    method: req.method,
                    path: req.path,
                    queryString: req.queryString,
                    headers: req.headers,
                    bodyData: req.bodyData,
                    connection: connection
                )
            }
        }
    }

    // MARK: - HTTP Network Response Serialization

    nonisolated func sendJSON(connection: DinoConnection, status: String = "200 OK", object: Any, origin: String? = nil) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]) {
            sendRaw(connection: connection, status: status, contentType: "application/json; charset=utf-8", data: data, origin: origin)
        } else {
            sendResponse(connection: connection, status: "500 Internal Server Error", body: "{\"error\":\"JSON encoding error\",\"code\":\"INTERNAL_ERROR\",\"success\":false}", origin: origin)
        }
    }

    nonisolated func sendResponse(connection: DinoConnection, status: String, body: String, origin: String? = nil) {
        let bodyData = Data(body.utf8)
        sendRaw(connection: connection, status: status, contentType: "application/json; charset=utf-8", data: bodyData, origin: origin)
    }

    nonisolated func sendRaw(connection: DinoConnection, status: String = "200 OK", contentType: String, data: Data, extraHeaders: String = "", origin: String? = nil) {
        var corsHeaders = ""
        if let origin = origin, !origin.isEmpty, Self.isAllowedOrigin(origin) {
            corsHeaders = """
            Access-Control-Allow-Origin: \(origin)\r
            Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS\r
            Access-Control-Allow-Headers: Authorization, Content-Type, X-Dino-Token\r\n
            """
        }
        let headers = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(data.count)\r
        \(extraHeaders)\(corsHeaders)Connection: close\r
        \r\n
        """
        var responseData = Data(headers.utf8)
        if !connection.suppressBody {
            responseData.append(data)
        }

        connection.send(responseData, closeAfter: true)
    }
}
