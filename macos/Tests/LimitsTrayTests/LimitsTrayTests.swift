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

        XCTAssertEqual(s.source, .fallbackLogs)
        XCTAssertTrue(s.isStale(now: s.at))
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
        let fresh = Snapshot(at: now.addingTimeInterval(-300), rows: [], source: .live)
        let staleAge = Snapshot(at: now.addingTimeInterval(-3600), rows: [], source: .live)
        let unknown = Snapshot(at: now.addingTimeInterval(-60), rows: [])
        let logs = Snapshot(at: now.addingTimeInterval(-60), rows: [], source: .fallbackLogs)
        let cache = Snapshot(at: now.addingTimeInterval(-60), rows: [], source: .cache)
        let expiredReset = Snapshot(
            at: now,
            rows: [Limit(name: "5 часов", left: 50, reset: now.addingTimeInterval(-1))],
            source: .live
        )
        XCTAssertFalse(fresh.isStale(now: now))
        XCTAssertTrue(staleAge.isStale(now: now))
        XCTAssertTrue(unknown.isStale(now: now))
        XCTAssertTrue(logs.isStale(now: now))
        XCTAssertTrue(cache.isStale(now: now))
        XCTAssertTrue(expiredReset.hasExpiredReset(now: now))
        XCTAssertTrue(expiredReset.isStale(now: now))
    }

    func testCodexLiveProtocolAndParsing() throws {
        XCTAssertEqual(CodexLive.clientVersion, "1.3.0")

        let initData = Data(CodexLive.buildInitializeRequest(id: 1).utf8)
        let initObj = try XCTUnwrap(JSONSerialization.jsonObject(with: initData) as? [String: Any])
        XCTAssertEqual(initObj["id"] as? Int, 1)
        XCTAssertEqual(initObj["method"] as? String, "initialize")
        let initParams = try XCTUnwrap(initObj["params"] as? [String: Any])
        let clientInfo = try XCTUnwrap(initParams["clientInfo"] as? [String: Any])
        XCTAssertEqual(clientInfo["name"] as? String, "LimitsTray")
        XCTAssertEqual(clientInfo["version"] as? String, "1.3.0")

        XCTAssertEqual(CodexLive.buildInitializedNotification(), #"{"method":"initialized"}"#)

        let readData = Data(CodexLive.buildRateLimitsReadRequest(id: 2).utf8)
        let readObj = try XCTUnwrap(JSONSerialization.jsonObject(with: readData) as? [String: Any])
        XCTAssertEqual(readObj["id"] as? Int, 2)
        XCTAssertEqual(readObj["method"] as? String, "account/rateLimits/read")

        let observed = Date(timeIntervalSince1970: 1_772_359_200)

        // Strict bucket selection: map without "codex" must NOT fall back to legacy rateLimits.
        let wrongBucketMap: [String: Any] = [
            "rateLimitsByLimitId": [
                "other": ["primary": ["usedPercent": 10, "windowDurationMins": 300]]
            ],
            "rateLimits": [
                "limitId": "codex",
                "primary": ["usedPercent": 20, "windowDurationMins": 300]
            ]
        ]
        XCTAssertNil(CodexLive.parseRateLimitsResult(wrongBucketMap, observedAt: observed))

        // Non-dict rateLimitsByLimitId must fail closed.
        let malformedMap: [String: Any] = [
            "rateLimitsByLimitId": NSNull(),
            "rateLimits": ["limitId": "codex", "primary": ["usedPercent": 20, "windowDurationMins": 300]]
        ]
        XCTAssertNil(CodexLive.parseRateLimitsResult(malformedMap, observedAt: observed))

        // Valid codex bucket: 100% used = 0% left, missing usedPercent = nil ("—"), empty window skipped.
        let validMap: [String: Any] = [
            "accountId": "user-codex@example.com",
            "rateLimitsByLimitId": [
                "codex": [
                    "primary": [
                        "usedPercent": 100,
                        "windowDurationMins": 300,
                        "resetsAt": 1_772_362_800
                    ],
                    "secondary": [
                        "windowDurationMins": 10080,
                        "resetsAt": 1_772_964_000
                    ]
                ],
                "other": [
                    "primary": ["usedPercent": 1, "windowDurationMins": 300]
                ]
            ]
        ]
        let parsed = try XCTUnwrap(CodexLive.parseRateLimitsResult(validMap, observedAt: observed))
        XCTAssertEqual(parsed.source, .live)
        XCTAssertNotNil(parsed.account)
        XCTAssertFalse(parsed.account!.contains("example.com"))
        XCTAssertEqual(parsed.rows.count, 2)
        XCTAssertEqual(parsed.rows[0].name, "5 часов")
        XCTAssertEqual(parsed.rows[0].left, 0)
        XCTAssertEqual(parsed.rows[0].percentText, "0%")
        XCTAssertEqual(parsed.rows[1].name, "Неделя")
        XCTAssertNil(parsed.rows[1].left)
        XCTAssertEqual(parsed.rows[1].percentText, "—")

        // Clamping and boolean rejection.
        let edgeMap: [String: Any] = [
            "rateLimits": [
                "limitId": "codex",
                "primary": ["usedPercent": 120, "windowDurationMins": 300],
                "secondary": ["usedPercent": true, "windowDurationMins": 120]
            ]
        ]
        let edge = try XCTUnwrap(CodexLive.parseRateLimitsResult(edgeMap, observedAt: observed))
        XCTAssertEqual(edge.rows[0].left, 0)
        XCTAssertEqual(edge.rows[1].name, "2 ч")
        XCTAssertNil(edge.rows[1].left)

        // Legacy non-codex bucket rejected.
        let legacyOther: [String: Any] = [
            "rateLimits": [
                "limitId": "something-else",
                "primary": ["usedPercent": 5, "windowDurationMins": 300]
            ]
        ]
        XCTAssertNil(CodexLive.parseRateLimitsResult(legacyOther, observedAt: observed))

        // Completely empty windows produce nil.
        let emptyWindows: [String: Any] = [
            "rateLimits": [
                "primary": [:],
                "secondary": [:]
            ]
        ]
        XCTAssertNil(CodexLive.parseRateLimitsResult(emptyWindows, observedAt: observed))
    }

    func testCodexLiveJSONSerializationZeroOneAndBool() throws {
        let observed = Date(timeIntervalSince1970: 1_772_359_200)
        let cases: [(json: String, expectedLeft: Double?)] = [
            (#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":0,"windowDurationMins":300}}}"#, 100),
            (#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":1,"windowDurationMins":300}}}"#, 99),
            (#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":100,"windowDurationMins":300}}}"#, 0),
            (#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":true,"windowDurationMins":300}}}"#, nil)
        ]

        for testCase in cases {
            let obj = try JSONSerialization.jsonObject(with: Data(testCase.json.utf8))
            let snapshot = try XCTUnwrap(CodexLive.parseRateLimitsResult(obj, observedAt: observed), testCase.json)
            XCTAssertEqual(snapshot.rows.count, 1, testCase.json)
            XCTAssertEqual(snapshot.rows[0].left, testCase.expectedLeft, testCase.json)
        }
    }

    func testCodexLiveMatchingErrorAndCoordinator() throws {
        let lines = [
            "",
            "not json",
            #"{"method":"notification","params":{}}"#,
            #"{"id":99,"result":{}}"#,
            #"{"id":2,"result":{"ok":true}}"#
        ]
        let matched = try XCTUnwrap(CodexLive.readMatchingResponse(from: lines, expectedId: 2))
        XCTAssertEqual(matched["id"] as? Int, 2)
        XCTAssertNil(CodexLive.readMatchingResponse(from: lines, expectedId: 3))

        XCTAssertEqual(CodexLive.classifyError(["code": 401, "message": "nope"]), .authOrPolicyError)
        XCTAssertEqual(CodexLive.classifyError(["code": -32001, "message": "err"]), .authOrPolicyError)
        XCTAssertEqual(CodexLive.classifyError(["code": 500, "message": "Please login again"]), .authOrPolicyError)
        XCTAssertEqual(CodexLive.classifyError(["code": 500, "message": "temporary timeout"]), .transientError)

        XCTAssertFalse(CodexLive.isSafePath(""))
        XCTAssertFalse(CodexLive.isSafePath("/tmp/bad&path"))
        XCTAssertFalse(CodexLive.isSafePath("/tmp/bad|path"))
        XCTAssertFalse(CodexLive.isSafePath("/tmp/bad\"path"))
        XCTAssertTrue(CodexLive.isSafePath("/opt/homebrew/bin/codex"))

        let tempBin = FileManager.default.temporaryDirectory
            .appendingPathComponent("limitstray-bin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempBin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBin) }
        XCTAssertNil(CodexLive.resolveCommand(pathEnv: tempBin.path))

        let fakeCodex = tempBin.appendingPathComponent("codex")
        try "#!/bin/sh\nexit 0\n".write(to: fakeCodex, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCodex.path)
        let cmd = try XCTUnwrap(CodexLive.resolveCommand(pathEnv: tempBin.path))
        XCTAssertEqual(cmd.executablePath, fakeCodex.path)
        XCTAssertEqual(cmd.arguments, ["app-server", "--listen", "stdio://"])

        // Reader override hook.
        let expected = CodexReadResult(status: .unavailable, snapshot: nil)
        CodexLive.readerOverride = { expected }
        defer { CodexLive.readerOverride = nil }
        XCTAssertEqual(CodexLive.read(), expected)

        // RefreshCoordinator rate limiting and backoff.
        let coord = RefreshCoordinator()
        let t0 = Date(timeIntervalSince1970: 1_772_359_200)
        XCTAssertTrue(coord.shouldAttemptLive(now: t0, fromHover: false))
        coord.markLiveAttempt(now: t0)
        XCTAssertFalse(coord.shouldAttemptLive(now: t0.addingTimeInterval(5), fromHover: true))
        XCTAssertTrue(coord.shouldAttemptLive(now: t0.addingTimeInterval(11), fromHover: true))
        XCTAssertFalse(coord.shouldAttemptLive(now: t0.addingTimeInterval(11), fromHover: false))
        XCTAssertTrue(coord.shouldAttemptLive(now: t0.addingTimeInterval(26), fromHover: false))

        coord.recordLiveResult(.transientError, now: t0)
        XCTAssertEqual(coord.consecutiveFailures, 1)
        XCTAssertFalse(coord.shouldAttemptLive(now: t0.addingTimeInterval(10), fromHover: true))
        coord.recordLiveResult(.ok, now: t0.addingTimeInterval(20))
        XCTAssertEqual(coord.consecutiveFailures, 0)

        coord.recordLiveResult(.unavailable, now: t0.addingTimeInterval(30))
        XCTAssertFalse(coord.shouldAttemptLive(now: t0.addingTimeInterval(60), fromHover: true))

        coord.recordLiveResult(.authOrPolicyError, now: t0.addingTimeInterval(200))
        XCTAssertTrue(coord.authOrPolicyBlocked)
        XCTAssertFalse(coord.shouldAttemptLive(now: t0.addingTimeInterval(100_000), fromHover: true))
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

    func testBurnRateGoldenCasesAndEdgeCases() throws {
        let t0 = Date(timeIntervalSince1970: 1_772_359_200) // 2026-03-01T10:00:00Z
        let reset = t0.addingTimeInterval(4 * 3600)

        // Golden case 1: 20%, -8 pp/h, 4h left -> runway 2h30m, deficit 1h30m, critical.
        let fast = BurnStore()
        fast.record(source: "codex", window: "5 часов", remainingPct: 28, reset: reset, observedAt: t0.addingTimeInterval(-3600))
        fast.record(source: "codex", window: "5 часов", remainingPct: 24, reset: reset, observedAt: t0.addingTimeInterval(-1800))
        fast.record(source: "codex", window: "5 часов", remainingPct: 20, reset: reset, observedAt: t0)
        let f1 = fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset), now: t0)
        XCTAssertEqual(f1.status, .critical)
        XCTAssertEqual(f1.icon, "🔴")
        XCTAssertEqual(f1.ratePerHour ?? 0, 8, accuracy: 0.01)
        XCTAssertEqual(f1.runwayHours ?? 0, 2.5, accuracy: 0.01)
        XCTAssertEqual(f1.line1, "−8 п.п./ч · ~2 ч 30 мин")
        XCTAssertEqual(f1.line2, "На 1 ч 30 мин не хватит")

        // Golden case 2: 20%, -3 pp/h, 4h left -> runway 6h40m, ~8% projected, ok.
        let slow = BurnStore()
        slow.record(source: "codex", window: "5 часов", remainingPct: 23, reset: reset, observedAt: t0.addingTimeInterval(-3600))
        slow.record(source: "codex", window: "5 часов", remainingPct: 21.5, reset: reset, observedAt: t0.addingTimeInterval(-1800))
        slow.record(source: "codex", window: "5 часов", remainingPct: 20, reset: reset, observedAt: t0)
        let f2 = slow.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset), now: t0)
        XCTAssertEqual(f2.status, .ok)
        XCTAssertEqual(f2.icon, "🟢")
        XCTAssertEqual(f2.runwayHours ?? 0, 20.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(f2.projectedPct ?? 0, 8, accuracy: 0.05)
        XCTAssertEqual(f2.line1, "−3 п.п./ч · ~6 ч 40 мин")
        XCTAssertEqual(f2.line2, "К сбросу ~8%")

        // Golden case 3: no fresh measurements -> unknown, never promises enough.
        let empty = BurnStore()
        let f3 = empty.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset), now: t0)
        XCTAssertEqual(f3.status, .unknown)
        XCTAssertEqual(f3.icon, "⚪")
        XCTAssertFalse(f3.line2.localizedCaseInsensitiveContains("Хватит"))

        // Borderline yellow: 20%, -4.5 pp/h, 4h left -> ~2% projected.
        let warn = BurnStore()
        warn.record(source: "codex", window: "5 часов", remainingPct: 24.5, reset: reset, observedAt: t0.addingTimeInterval(-3600))
        warn.record(source: "codex", window: "5 часов", remainingPct: 22.25, reset: reset, observedAt: t0.addingTimeInterval(-1800))
        warn.record(source: "codex", window: "5 часов", remainingPct: 20, reset: reset, observedAt: t0)
        let fw = warn.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset), now: t0)
        XCTAssertEqual(fw.status, .warning)
        XCTAssertEqual(fw.icon, "🟡")

        // Zero burn: no infinity.
        let flat = BurnStore()
        flat.record(source: "codex", window: "5 часов", remainingPct: 50, reset: reset, observedAt: t0.addingTimeInterval(-3600))
        flat.record(source: "codex", window: "5 часов", remainingPct: 50, reset: reset, observedAt: t0.addingTimeInterval(-1800))
        flat.record(source: "codex", window: "5 часов", remainingPct: 50, reset: reset, observedAt: t0)
        let fz = flat.evaluate(source: "codex", row: Limit(name: "5 часов", left: 50, reset: reset), now: t0)
        XCTAssertEqual(fz.ratePerHour, 0)
        XCTAssertNil(fz.runwayHours)
        XCTAssertEqual(fz.line1, "Расход не наблюдался")

        // Single point, duplicate timestamp, short span (<15 min).
        let dup = BurnStore()
        XCTAssertTrue(dup.record(source: "codex", window: "5 часов", remainingPct: 50, reset: reset, observedAt: t0))
        XCTAssertFalse(dup.record(source: "codex", window: "5 часов", remainingPct: 49, reset: reset, observedAt: t0))
        XCTAssertFalse(dup.record(source: "codex", window: "5 часов", remainingPct: 49, reset: reset, observedAt: t0.addingTimeInterval(-60)))
        XCTAssertEqual(dup.evaluate(source: "codex", row: Limit(name: "5 часов", left: 50, reset: reset), now: t0).status, .unknown)
        dup.record(source: "codex", window: "5 часов", remainingPct: 49, reset: reset, observedAt: t0.addingTimeInterval(300))
        dup.record(source: "codex", window: "5 часов", remainingPct: 48, reset: reset, observedAt: t0.addingTimeInterval(600))
        XCTAssertEqual(dup.evaluate(source: "codex", row: Limit(name: "5 часов", left: 48, reset: reset), now: t0.addingTimeInterval(600)).status, .unknown)

        // Stale, reset mismatch, reset due, zero remaining.
        XCTAssertEqual(fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset.addingTimeInterval(7200)), now: t0.addingTimeInterval(61 * 60)).line1, "Данные устарели")
        XCTAssertEqual(fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset.addingTimeInterval(7200)), now: t0).status, .unknown)
        XCTAssertEqual(fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: t0), now: t0).line1, "Ожидается обновление")
        XCTAssertEqual(fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 0, reset: reset), now: t0).status, .critical)

        // Epoch resets: account switch (hashed), quota jump, reset shift.
        let epochStore = BurnStore()
        let accA = BurnHistory.hashAccount("user-a@example.com")
        let accB = BurnHistory.hashAccount("user-b@example.com")
        XCTAssertNotNil(accA)
        XCTAssertFalse(accA!.contains("example.com"))
        epochStore.record(source: "antigravity", window: "Gemini · 5 часов", remainingPct: 80, reset: reset, observedAt: t0.addingTimeInterval(-2400), accountHash: accA)
        epochStore.record(source: "antigravity", window: "Gemini · 5 часов", remainingPct: 70, reset: reset, observedAt: t0.addingTimeInterval(-1200), accountHash: accA)
        epochStore.record(source: "antigravity", window: "Gemini · 5 часов", remainingPct: 60, reset: reset, observedAt: t0, accountHash: accA)
        let e1 = epochStore.all.first!.epoch
        epochStore.record(source: "antigravity", window: "Gemini · 5 часов", remainingPct: 55, reset: reset, observedAt: t0.addingTimeInterval(300), accountHash: accB)
        XCTAssertEqual(epochStore.all.first!.epoch, e1 + 1)
        XCTAssertEqual(epochStore.all.first!.points.count, 1)
        epochStore.record(source: "antigravity", window: "Gemini · 5 часов", remainingPct: 90, reset: reset, observedAt: t0.addingTimeInterval(600), accountHash: accB)
        XCTAssertEqual(epochStore.all.first!.epoch, e1 + 2)
        epochStore.record(source: "antigravity", window: "Gemini · 5 часов", remainingPct: 85, reset: reset.addingTimeInterval(5 * 3600), observedAt: t0.addingTimeInterval(900), accountHash: accB)
        XCTAssertEqual(epochStore.all.first!.epoch, e1 + 3)

        // Clamping [0, 100].
        let clampStore = BurnStore()
        clampStore.record(source: "codex", window: "5 часов", remainingPct: 150, reset: reset, observedAt: t0.addingTimeInterval(-1800))
        clampStore.record(source: "codex", window: "5 часов", remainingPct: -20, reset: reset, observedAt: t0)
        XCTAssertEqual(clampStore.all.first!.points[0].left, 100)
        XCTAssertEqual(clampStore.all.first!.points[1].left, 0)

        // Weekly window retention: 1 pp/h with 80% left -> runway 80h -> Critical at 5d (120h), Ok at 2d (48h).
        let weeklyCrit = BurnStore()
        let reset5d = t0.addingTimeInterval(5 * 24 * 3600)
        for step in stride(from: -12, through: -2, by: 2) {
            let left = 90.0 - Double((step + 12))
            weeklyCrit.record(source: "codex", window: "Неделя", remainingPct: left, reset: reset5d, observedAt: t0.addingTimeInterval(Double(step) * 3600))
        }
        let fwc = weeklyCrit.evaluate(source: "codex", row: Limit(name: "Неделя", left: 80, reset: reset5d), now: t0)
        XCTAssertEqual(fwc.status, .critical)
        XCTAssertEqual(fwc.ratePerHour ?? 0, 1, accuracy: 0.05)
        XCTAssertEqual(fwc.deficitHours ?? 0, 40, accuracy: 0.5)

        let weeklyOk = BurnStore()
        let reset2d = t0.addingTimeInterval(2 * 24 * 3600)
        for step in stride(from: -12, through: -2, by: 2) {
            let left = 90.0 - Double((step + 12))
            weeklyOk.record(source: "codex", window: "Неделя", remainingPct: left, reset: reset2d, observedAt: t0.addingTimeInterval(Double(step) * 3600))
        }
        let fwo = weeklyOk.evaluate(source: "codex", row: Limit(name: "Неделя", left: 80, reset: reset2d), now: t0)
        XCTAssertEqual(fwo.status, .ok)
        XCTAssertEqual(fwo.projectedPct ?? 0, 32, accuracy: 0.5)

        // Volatility / spike detection.
        let spike = BurnStore()
        spike.record(source: "codex", window: "5 часов", remainingPct: 60, reset: reset, observedAt: t0.addingTimeInterval(-90 * 60))
        spike.record(source: "codex", window: "5 часов", remainingPct: 58, reset: reset, observedAt: t0.addingTimeInterval(-60 * 60))
        spike.record(source: "codex", window: "5 часов", remainingPct: 56, reset: reset, observedAt: t0.addingTimeInterval(-30 * 60))
        spike.record(source: "codex", window: "5 часов", remainingPct: 54, reset: reset, observedAt: t0.addingTimeInterval(-15 * 60))
        spike.record(source: "codex", window: "5 часов", remainingPct: 35, reset: reset, observedAt: t0.addingTimeInterval(-10 * 60))
        spike.record(source: "codex", window: "5 часов", remainingPct: 34, reset: reset, observedAt: t0)
        let fs = spike.evaluate(source: "codex", row: Limit(name: "5 часов", left: 34, reset: reset), now: t0)
        XCTAssertTrue(fs.isVolatile)
        XCTAssertTrue(fs.line2.contains("неустойчивый темп"))

        // Ring buffer bound: 200 short-window points cap at <= 120.
        let ring = BurnStore()
        for i in 0..<200 {
            ring.record(source: "codex", window: "5 часов", remainingPct: max(0, 100 - Double(i) * 0.1), reset: reset, observedAt: t0.addingTimeInterval(Double(i) * 60))
        }
        XCTAssertLessThanOrEqual(ring.all.first!.points.count, 120)

        // Persistence, clear, privacy, and legacy settings migration.
        let tempHistory = FileManager.default.temporaryDirectory
            .appendingPathComponent("limitstray-burn-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempHistory) }
        let persisted = BurnStore(fileURL: tempHistory)
        persisted.record(source: "codex", window: "5 часов", remainingPct: 28, reset: reset, observedAt: t0.addingTimeInterval(-3600))
        persisted.record(source: "codex", window: "5 часов", remainingPct: 24, reset: reset, observedAt: t0.addingTimeInterval(-1800))
        persisted.record(source: "codex", window: "5 часов", remainingPct: 20, reset: reset, observedAt: t0)
        persisted.save()
        let rawJSON = try String(contentsOf: tempHistory, encoding: .utf8)
        XCTAssertFalse(rawJSON.contains("@example.com"))
        let reloaded = BurnStore.load(from: tempHistory)
        XCTAssertEqual(reloaded.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: reset), now: t0).status, .critical)
        reloaded.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempHistory.path))
        XCTAssertTrue(reloaded.all.isEmpty)

        let legacyJSON = #"{"hideEmpty":true,"resetNews":false,"theme":"dark","hidden":[]}"#
        let migrated = try JSONDecoder().decode(Settings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(migrated.showForecast)

        // Simple single-line Russian forecast presentation (deterministic local timezone).
        let tzPlus5 = TimeZone(secondsFromGMT: 5 * 3600)!
        let localNow = Date(timeIntervalSince1970: 1_798_436_100) // 2026-12-28T05:35:00Z == 10:35 +05:00
        let shortRunway = BurnForecast(
            status: .critical, ratePerHour: 6, runwayHours: 3.0 + 20.0 / 60.0,
            projectedPct: -5, deficitHours: 0.5, isVolatile: false,
            minRate: 6, maxRate: 6, line1: "", line2: ""
        )
        XCTAssertEqual(shortRunway.simpleText(now: localNow, timeZone: tzPlus5), "Хватит примерно на 3 ч 20 мин (до 13:55)")
        let longRunway = BurnForecast(
            status: .critical, ratePerHour: 1, runwayHours: 51,
            projectedPct: -10, deficitHours: 5, isVolatile: false,
            minRate: 1, maxRate: 1, line1: "", line2: ""
        )
        XCTAssertEqual(longRunway.simpleText(now: localNow, timeZone: tzPlus5), "Хватит примерно на 2 д 3 ч (до 30.12 13:35)")
        XCTAssertEqual(f2.simpleText(now: localNow, timeZone: tzPlus5), "Хватит до сброса")
        XCTAssertEqual(fw.simpleText(now: localNow, timeZone: tzPlus5), "Хватит до сброса")
        XCTAssertEqual(fz.simpleText(now: localNow, timeZone: tzPlus5), "Хватит до сброса")
        XCTAssertEqual(f3.simpleText(now: localNow, timeZone: tzPlus5), "Прогноз недоступен")
        XCTAssertEqual(
            fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 20, reset: t0.addingTimeInterval(-60)), now: t0)
                .simpleText(now: localNow, timeZone: tzPlus5),
            "Прогноз недоступен"
        )
        XCTAssertEqual(
            fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: nil, reset: reset), now: t0)
                .simpleText(now: localNow, timeZone: tzPlus5),
            "Прогноз недоступен"
        )
        XCTAssertEqual(
            fast.evaluate(source: "codex", row: Limit(name: "5 часов", left: 0, reset: reset), now: t0)
                .simpleText(now: localNow, timeZone: tzPlus5),
            "Прогноз недоступен"
        )
        let volatileCrit = BurnForecast(
            status: .critical, ratePerHour: 6, runwayHours: 3.0,
            projectedPct: -5, deficitHours: 0.5, isVolatile: true,
            minRate: 2, maxRate: 10, line1: "", line2: ""
        )
        XCTAssertEqual(volatileCrit.simpleText(now: localNow, timeZone: tzPlus5), "Прогноз недоступен")
    }

    func testBurnStoreLoadDefaultAndExplicitNil() {
        // Omitted argument uses BurnHistory.defaultURL without referencing private members.
        let defaultStore = BurnStore.load()
        XCTAssertNotNil(defaultStore)

        // Explicit nil creates an isolated in-memory store (no disk read/write).
        let inMemory = BurnStore.load(from: nil)
        XCTAssertTrue(inMemory.all.isEmpty)
        let now = Date(timeIntervalSince1970: 1_772_359_200)
        XCTAssertTrue(inMemory.record(source: "codex", window: "5 часов", remainingPct: 80, reset: nil, observedAt: now))
        XCTAssertEqual(inMemory.all.count, 1)
        inMemory.save()
        inMemory.clear()
        XCTAssertTrue(inMemory.all.isEmpty)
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
