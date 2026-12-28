import Darwin
import Foundation
import XCTest
@testable import LimitsTrayCore

final class LimitsTrayTests: XCTestCase {
    func testCodexParsingAndFormatting() {
        let line = """
        {"type":"event_msg","timestamp":"2026-01-01T00:00:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":4,"window_minutes":300,"resets_at":1767229200},"secondary":{"used_percent":1,"window_minutes":10080}}}}
        """
        let snapshot = Sources.parseCodex(line: line)
        XCTAssertNotNil(snapshot)
        guard let s = snapshot else { return }

        XCTAssertEqual(s.rows.count, 2)
        XCTAssertEqual(s.rows[0].name, "5 часов")
        XCTAssertEqual(s.rows[0].percentText, "96%")
        XCTAssertEqual(s.rows[1].name, "Неделя")
        XCTAssertEqual(s.rows[1].percentText, "99%")

        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertTrue(s.rows[0].when(now: s.at, timeZone: utc).hasSuffix("1 ч 0 мин"))
        XCTAssertEqual(s.rows[0].when(now: s.at.addingTimeInterval(3600), timeZone: utc), "Ждём обновления")
        XCTAssertEqual(s.rows[1].when(now: s.at, timeZone: utc), "Срок не указан")

        let plusThree = TimeZone(secondsFromGMT: 3 * 3600)!
        XCTAssertTrue(s.rows[0].when(now: s.at, timeZone: plusThree).hasPrefix("01.01 04:00"))
    }

    func testCodexSessionsEmptyAndPartialLines() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("limitstray-codex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Missing directory returns nil safely.
        XCTAssertNil(Sources.codex(sessionsRoot: tempDir))

        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        // Empty directory returns nil safely.
        XCTAssertNil(Sources.codex(sessionsRoot: tempDir))

        let sessionFile = tempDir.appendingPathComponent("session.jsonl")
        let content = """
        {"type":"event_msg","timestamp":"2026-01-01T00:00:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":25,"window_minutes":300,"resets_at":1767229200}}}}
        {"type":"event_msg","timestamp":"2026-01-01T00:05:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":
        """
        try content.write(to: sessionFile, atomically: true, encoding: .utf8)
        let snapshot = Sources.codex(sessionsRoot: tempDir)
        XCTAssertEqual(snapshot?.rows.first?.percentText, "75%")
    }

    func testAntigravityModelsAndQuotas() {
        let configs: [[String: Any]] = [
            ["label": "M (High)", "quotaInfo": ["remainingFraction": 0.2]],
            ["label": "M (Low)", "quotaInfo": ["remainingFraction": 0.2]],
            ["label": "N", "quotaInfo": [:]],
            ["label": "O", "quotaInfo": ["resetTime": "2026-01-01T00:00:00Z"]]
        ]
        let rows = Sources.models(from: configs)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].name, "M")
        XCTAssertEqual(rows[0].percentText, "20%")
        XCTAssertNil(rows[1].left)
        XCTAssertEqual(rows[1].percentText, "—")
        XCTAssertEqual(rows[2].left, 0)
        XCTAssertEqual(rows[2].percentText, "0%")

        let models = [
            Limit(name: "Gemini Helium", left: 19, reset: nil),
            Limit(name: "Gemini Hydrogen", left: 19, reset: nil),
            Limit(name: "Claude", left: 60, reset: nil)
        ]
        let groups: [[String: Any]] = [
            [
                "displayName": "Gemini Models",
                "buckets": [
                    ["window": "weekly", "remainingFraction": 0.19],
                    ["window": "5h", "remainingFraction": 1.0],
                    ["window": "daily", "remainingFraction": 0.4]
                ]
            ]
        ]
        let limits = Sources.quotas(groups: groups, models: models)
        XCTAssertEqual(limits.map(\.name), ["Gemini · 5 часов", "Gemini · Сутки", "Gemini · Неделя", "Claude"])
        XCTAssertEqual(limits[0].left, 100)
        XCTAssertEqual(limits[2].left, 19)
        XCTAssertEqual(Sources.quotas(groups: [], models: models).count, 2)
    }

    func testSettingsFiltersAndPersistence() throws {
        let rows = [
            Limit(name: "M", left: 20, reset: nil),
            Limit(name: "N", left: nil, reset: nil),
            Limit(name: "O", left: 0, reset: Date(timeIntervalSince1970: 1_767_225_600))
        ]
        let options = Settings()
        XCTAssertTrue(options.hideEmpty)
        XCTAssertFalse(options.resetNews)
        XCTAssertEqual(rows.filter { options.shouldShow($0) }, [rows[0], rows[2]])

        options.hideEmpty = false
        options.hidden.insert("M")
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("limitstray-settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }
        XCTAssertTrue(options.save(to: tempFile))

        let loaded = Settings.load(from: tempFile)
        XCTAssertEqual(rows.filter { loaded.shouldShow($0) }, [rows[1], rows[2]])
        XCTAssertFalse(loaded.resetNews)
    }

    func testCacheStaleness() {
        let now = Date()
        let fresh = Snapshot(at: now.addingTimeInterval(-300), rows: [])
        let stale = Snapshot(at: now.addingTimeInterval(-3600), rows: [])
        XCTAssertFalse(fresh.isStale(now: now))
        XCTAssertTrue(stale.isStale(now: now))
    }

    func testLocalServerOwnershipGateAndZeroBytesSent() throws {
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        XCTAssertGreaterThanOrEqual(listenFD, 0)
        defer { _ = Darwin.close(listenFD) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: UInt32(INADDR_LOOPBACK).bigEndian)

        let bindOK = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(listenFD, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bindOK, 0)
        XCTAssertEqual(Darwin.listen(listenFD, 2), 0)

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let gotName = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.getsockname(listenFD, sa, &boundLen)
            }
        }
        XCTAssertEqual(gotName, 0)
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))

        // 1. Unexpected owner must be rejected BEFORE sending any headers (0 bytes read by server).
        let rejectExpectation = expectation(description: "unexpected owner receives zero bytes")
        var bytesReceivedFromRejected = -1
        DispatchQueue.global().async {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD >= 0 {
                var buf = [UInt8](repeating: 0, count: 1024)
                bytesReceivedFromRejected = Darwin.recv(clientFD, &buf, buf.count, 0)
                _ = Darwin.close(clientFD)
            }
            rejectExpectation.fulfill()
        }

        XCTAssertThrowsError(
            try LocalServer.sendRequest(
                port: port,
                expectedPID: 1, // launchd does not own our test listener socket
                method: "POST",
                path: "/test",
                headers: ["X-Codeium-Csrf-Token": "dummy-token"],
                body: Data("{}".utf8)
            )
        ) { error in
            XCTAssertEqual(error as? LocalServerError, .unexpectedOwner)
        }

        wait(for: [rejectExpectation], timeout: 5)
        XCTAssertEqual(bytesReceivedFromRejected, 0, "No headers or bytes may be sent to an unverified owner")

        // 2. Verified owner succeeds and parses chunked HTTP/1.1 response.
        let acceptExpectation = expectation(description: "verified owner receives request")
        var receivedRequest = ""
        DispatchQueue.global().async {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD >= 0 {
                var buf = [UInt8](repeating: 0, count: 2048)
                let n = Darwin.recv(clientFD, &buf, buf.count, 0)
                if n > 0 {
                    receivedRequest = String(decoding: buf[0..<n], as: UTF8.self)
                }
                let response = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nok\r\n0\r\n\r\n"
                _ = response.withCString { ptr in
                    Darwin.send(clientFD, ptr, strlen(ptr), 0)
                }
                _ = Darwin.close(clientFD)
            }
            acceptExpectation.fulfill()
        }

        let response = try LocalServer.sendRequest(
            port: port,
            expectedPID: getpid(),
            method: "POST",
            path: "/test",
            headers: ["X-Codeium-Csrf-Token": "dummy-token"],
            body: Data("{}".utf8)
        )
        wait(for: [acceptExpectation], timeout: 5)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(data: response.body, encoding: .utf8), "ok")
        XCTAssertTrue(receivedRequest.contains("X-Codeium-Csrf-Token: dummy-token"))
    }

    func testResetNewsParsingDeduplicationAndRetryAfter() throws {
        XCTAssertFalse(Settings().resetNews, "Reset forecasts must be opt-in")

        let json = """
        {"updated_at":"2026-03-01T10:00:00Z","last_reset_at":"2026-02-28T10:00:00Z",
         "probabilities":{"rounded_24h":11,"rounded_48h":20},
         "latest_alert":{"kind":"watch","state":"active","window":{
           "start_at":"2026-03-01T11:00:00Z","end_at":"2026-03-01T12:00:00Z"}}}
        """
        let news = try ResetNews.parse(data: Data(json.utf8))
        let now = news.updated
        let before = ResetNews(
            updated: now.addingTimeInterval(-900),
            last: news.last,
            day: news.day,
            twoDays: news.twoDays,
            watch: false,
            start: news.start,
            end: news.end,
            target: news.target
        )
        let confirmed = ResetNews(
            updated: now.addingTimeInterval(900),
            last: now.addingTimeInterval(600),
            day: news.day,
            twoDays: news.twoDays,
            watch: false,
            start: nil,
            end: nil,
            target: nil
        )

        XCTAssertEqual(news.day, 11)
        XCTAssertEqual(news.twoDays, 20)
        XCTAssertNil(news.notification(previous: nil, now: now)) // Baseline never notifies
        XCTAssertNotNil(news.notification(previous: before, now: now)) // New watch notifies
        XCTAssertNil(news.notification(previous: news, now: now)) // Duplicate does not notify
        XCTAssertNil(news.notification(previous: before, now: now.addingTimeInterval(3 * 3600))) // Stale does not notify
        XCTAssertFalse(news.isActive(now: now.addingTimeInterval(2 * 3600)))
        XCTAssertNotNil(confirmed.notification(previous: news, now: confirmed.updated)) // Confirmed reset notifies
        XCTAssertNil(confirmed.notification(previous: confirmed, now: confirmed.updated)) // Deduplicated

        let retrySeconds = ResetNews.parseRetryAfter("1800", now: now)
        XCTAssertEqual(retrySeconds, now.addingTimeInterval(1800))

        let retryDate = ResetNews.parseRetryAfter("Sun, 01 Mar 2026 12:00:00 GMT", now: now)
        XCTAssertEqual(retryDate, now.addingTimeInterval(7200))
    }

    func testResetNewsUnavailableAPIAndRetryAfterHeader() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = ResetNewsClient(session: session)
        let now = Date(timeIntervalSince1970: 1_772_362_800)

        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), ResetNews.userAgent)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 503,
                httpVersion: "HTTP/1.1",
                headerFields: ["Retry-After": "3600"]
            )!
            return (response, Data())
        }

        do {
            _ = try await client.fetch(now: now)
            XCTFail("Expected HTTP 503 error")
        } catch let error as ResetNewsError {
            XCTAssertEqual(error, .httpStatus(503))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(client.nextCheck, now.addingTimeInterval(3600))
    }
}

private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
