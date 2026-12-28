import CLibProc
import Darwin
import Foundation

public enum LocalServerError: Error, Equatable {
    case invalidPort
    case socketFailed(Int32)
    case connectFailed(Int32)
    case localEndpointFailed
    case unexpectedOwner
    case processExited
    case sendFailed(Int32)
    case receiveFailed(Int32)
    case responseTooLarge
    case invalidResponse
}

public struct LocalHTTPResponse: Sendable {
    public let statusCode: Int
    public let body: Data
}

public enum LocalServer {
    public static let maxResponseBytes = 8 * 1024 * 1024
    public static let defaultTimeoutSeconds = 4

    public static func postJSON(
        port: Int,
        expectedPID: pid_t,
        path: String,
        csrfToken: String,
        timeoutSeconds: Int = defaultTimeoutSeconds
    ) throws -> LocalHTTPResponse {
        let headers = [
            "X-Codeium-Csrf-Token": csrfToken,
            "Connect-Protocol-Version": "1",
            "Content-Type": "application/json"
        ]
        return try sendRequest(
            port: port,
            expectedPID: expectedPID,
            method: "POST",
            path: path,
            headers: headers,
            body: Data("{}".utf8),
            timeoutSeconds: timeoutSeconds
        )
    }

    public static func sendRequest(
        port: Int,
        expectedPID: pid_t,
        method: String,
        path: String,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeoutSeconds: Int = defaultTimeoutSeconds,
        ownershipCheck: ((pid_t, UInt16, UInt16) -> Bool)? = nil
    ) throws -> LocalHTTPResponse {
        guard port > 0 && port <= Int(UInt16.max) else {
            throw LocalServerError.invalidPort
        }
        let serverPort = UInt16(port)

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw LocalServerError.socketFailed(errno)
        }
        defer { _ = Darwin.close(fd) }

        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        _ = withUnsafePointer(to: &tv) {
            Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }
        _ = withUnsafePointer(to: &tv) {
            Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = serverPort.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult == 0 else {
            throw LocalServerError.connectFailed(errno)
        }

        var localAddr = sockaddr_in()
        var localLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &localAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.getsockname(fd, sa, &localLen)
            }
        }
        guard nameResult == 0 else {
            throw LocalServerError.localEndpointFailed
        }
        let clientPort = UInt16(bigEndian: localAddr.sin_port)

        // Verify the accepted loopback connection belongs to the expected process
        // BEFORE sending any HTTP request line or headers (including CSRF token).
        // On macOS, `connect()` can return slightly before the server's `accept()`
        // installs a file descriptor for `proc_pidinfo`, so retry briefly.
        var isOwned = false
        for attempt in 0..<10 {
            let owned = ownershipCheck?(expectedPID, serverPort, clientPort)
                ?? (lt_socket_owned_by(expectedPID, serverPort, clientPort) == 1)
            if owned {
                isOwned = true
                break
            }
            if ownershipCheck != nil {
                break
            }
            if attempt < 9 {
                Darwin.usleep(10_000)
            }
        }
        guard isOwned else {
            throw LocalServerError.unexpectedOwner
        }
        if Darwin.kill(expectedPID, 0) != 0 && errno == ESRCH {
            throw LocalServerError.processExited
        }

        var requestText = "\(method) \(path) HTTP/1.1\r\n"
        requestText += "Host: 127.0.0.1:\(serverPort)\r\n"
        requestText += "Connection: close\r\n"
        for (key, value) in headers {
            requestText += "\(key): \(value)\r\n"
        }
        if let body = body {
            requestText += "Content-Length: \(body.count)\r\n"
        }
        requestText += "\r\n"

        var payload = Data(requestText.utf8)
        if let body = body {
            payload.append(body)
        }
        try writeAll(fd: fd, data: payload)

        let raw = try readAll(fd: fd, limit: maxResponseBytes + 65536)
        return try parseHTTPResponse(raw)
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var sent = 0
            while sent < rawBuffer.count {
                let n = Darwin.send(fd, base.advanced(by: sent), rawBuffer.count - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw LocalServerError.sendFailed(errno)
                }
                if n == 0 {
                    throw LocalServerError.sendFailed(EPIPE)
                }
                sent += n
            }
        }
    }

    private static func readAll(fd: Int32, limit: Int) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let n = buffer.withUnsafeMutableBytes { ptr in
                Darwin.recv(fd, ptr.baseAddress, ptr.count, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw LocalServerError.receiveFailed(errno)
            }
            if n == 0 {
                break
            }
            if result.count + n > limit {
                throw LocalServerError.responseTooLarge
            }
            result.append(contentsOf: buffer[0..<n])
        }
        return result
    }

    static func parseHTTPResponse(_ raw: Data) throws -> LocalHTTPResponse {
        let separator = Data([13, 10, 13, 10]) // \r\n\r\n
        guard let headerEnd = raw.range(of: separator) else {
            throw LocalServerError.invalidResponse
        }
        let headerData = raw[raw.startIndex..<headerEnd.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            throw LocalServerError.invalidResponse
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw LocalServerError.invalidResponse
        }
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, let statusCode = Int(parts[1]) else {
            throw LocalServerError.invalidResponse
        }

        var isChunked = false
        var contentLength: Int?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces).lowercased()
            if name == "transfer-encoding" && value.contains("chunked") {
                isChunked = true
            } else if name == "content-length", let length = Int(value), length >= 0 {
                contentLength = length
            }
        }

        let bodySlice = raw[headerEnd.upperBound..<raw.endIndex]
        let body: Data
        if isChunked {
            body = try decodeChunked(Data(bodySlice))
        } else if let contentLength = contentLength {
            guard bodySlice.count >= contentLength else {
                throw LocalServerError.invalidResponse
            }
            body = Data(bodySlice.prefix(contentLength))
        } else {
            body = Data(bodySlice)
        }

        guard body.count <= maxResponseBytes else {
            throw LocalServerError.responseTooLarge
        }
        return LocalHTTPResponse(statusCode: statusCode, body: body)
    }

    private static func decodeChunked(_ data: Data) throws -> Data {
        var output = Data()
        var index = data.startIndex
        let crlf = Data([13, 10])
        while index < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: index..<data.endIndex) else {
                throw LocalServerError.invalidResponse
            }
            guard let sizeLine = String(data: data[index..<lineEnd.lowerBound], encoding: .ascii) else {
                throw LocalServerError.invalidResponse
            }
            let sizeToken = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(sizeToken, radix: 16), chunkSize >= 0 else {
                throw LocalServerError.invalidResponse
            }
            index = lineEnd.upperBound
            if chunkSize == 0 {
                break
            }
            guard let chunkEnd = data.index(index, offsetBy: chunkSize, limitedBy: data.endIndex) else {
                throw LocalServerError.invalidResponse
            }
            if output.count + chunkSize > maxResponseBytes {
                throw LocalServerError.responseTooLarge
            }
            output.append(data[index..<chunkEnd])
            guard let nextCRLF = data.range(of: crlf, in: chunkEnd..<data.endIndex),
                  nextCRLF.lowerBound == chunkEnd else {
                throw LocalServerError.invalidResponse
            }
            index = nextCRLF.upperBound
        }
        return output
    }
}
