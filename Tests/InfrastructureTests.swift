import Foundation

@main
struct InfrastructureTests {
    private static var failures: [String] = []
    private static var assertionCount = 0

    static func main() throws {
        testRefreshPolicy()
        try testComputerUsePluginDiscovery()
        testProcessRunner()
        testLimitResetWatcher()
        testCodexAuthListJSON()

        if failures.isEmpty {
            print("Infrastructure tests passed (\(assertionCount) assertions).")
            return
        }

        for failure in failures {
            FileHandle.standardError.write(Data("FAIL: \(failure)\n".utf8))
        }
        exit(1)
    }

    private static func testLimitResetWatcher() {
        func limit(_ remaining: Int, key: String = "a") -> WatchedLimit { WatchedLimit(key: key, title: key, remaining: remaining) }
        var watcher = LimitResetWatcher()
        expect(watcher.observe([limit(10)]).isEmpty, "first observation never celebrates")
        expect(watcher.observe([limit(100)]).count == 1, "refill after being near the limit celebrates")
        expect(watcher.observe([limit(100)]).isEmpty, "a steady full window does not celebrate again")
        var relaxed = LimitResetWatcher()
        _ = relaxed.observe([limit(80)])
        expect(relaxed.observe([limit(100)]).isEmpty, "refill from a comfortable level does not celebrate")
        var drifting = LimitResetWatcher()
        _ = drifting.observe([limit(60)])
        _ = drifting.observe([limit(15)])
        expect(drifting.observe([limit(95)]).count == 1, "the lowest value since the last reset counts")
        var independent = LimitResetWatcher()
        _ = independent.observe([limit(10, key: "a"), limit(10, key: "b")])
        expect(independent.observe([limit(100, key: "a"), limit(10, key: "b")]).map(\.key) == ["a"], "windows are tracked independently")
    }

    private static func jwt(_ claims: [String: Any]) -> String {
        let body = (try? JSONSerialization.data(withJSONObject: claims)) ?? Data()
        let encoded = body.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "header.\(encoded).signature"
    }

    private static func testCodexAuthListJSON() {
        let document = """
        {"schema_version":1,"command":"list","active_account_key":"k2","accounts":[
          {"number":1,"account_key":"k1","email":"one@example.com","plan":"plus","active":false,
           "usage":{"primary":{"used_percent":0,"window_minutes":300,"resets_at":1794371372}}},
          {"number":2,"account_key":"k2","email":"two@example.com","plan":"unknown","active":true,"usage":null},
          {"number":3,"plan":"plus","active":false}
        ]}
        """
        let entries = CodexAuthListJSON.parse(document)
        expect(entries?.count == 2, "rows without an email are skipped")
        expect(entries?.first == CodexAuthListEntry(selector: "01", email: "one@example.com", plan: "Plus", isActive: false, accountKey: "k1"), "first row is read with a padded selector and capitalized plan")
        expect(entries?.last?.isActive == true && entries?.last?.plan == "Unknown", "active flag and unknown plan are read")
        expect(CodexAuthListJSON.parse(#"{"schema_version":1,"error":{"code":"usage","message":"unknown flag"}}"#) == nil, "an error document is not a listing")
        expect(CodexAuthListJSON.parse("  ACCOUNT  PLAN\n01 one@example.com Plus") == nil, "table output is not a listing")
        expect(CodexAuthListJSON.parse(#"{"command":"list","accounts":[]}"#)?.isEmpty == true, "an empty listing is still a listing")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertionCount += 1
        if !condition() { failures.append(message) }
    }

    private static func testRefreshPolicy() {
        let now = Date(timeIntervalSince1970: 1_000)
        expect(RefreshPolicy.shouldRefresh(lastRefresh: nil, now: now, ttl: 300, force: false), "missing reset snapshot should refresh")
        expect(!RefreshPolicy.shouldRefresh(lastRefresh: now.addingTimeInterval(-299), now: now, ttl: 300, force: false), "fresh reset snapshot should stay cached")
        expect(RefreshPolicy.shouldRefresh(lastRefresh: now.addingTimeInterval(-300), now: now, ttl: 300, force: false), "expired reset snapshot should refresh")
        expect(RefreshPolicy.shouldRefresh(lastRefresh: now, now: now, ttl: 300, force: true), "forced reset refresh should bypass cache")
    }

    private static func testComputerUsePluginDiscovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for version in ["1.0.799", "1.0.1000366", "1.2.1"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(version).appendingPathComponent("Codex Computer Use.app"),
                withIntermediateDirectories: true
            )
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("9.9.9"), withIntermediateDirectories: true)
        let found = ComputerUsePluginLocator.latestApp(in: root)
        expect(found?.deletingLastPathComponent().lastPathComponent == "1.2.1", "plugin discovery should use the newest valid numeric version")
        expect(found?.lastPathComponent == "Codex Computer Use.app", "plugin discovery should return the app bundle")
    }

    private static func testProcessRunner() {
        let environment = ProcessInfo.processInfo.environment
        let success = ProcessRunner.run("/bin/echo", ["healthy"], environment: environment, timeout: 2)
        expect(success.status == 0 && success.output.contains("healthy"), "process runner should capture successful output")
        let timeout = ProcessRunner.run("/bin/sleep", ["2"], environment: environment, timeout: 0.1)
        expect(timeout.status == 124 && timeout.output.contains("timed out"), "process runner should terminate stalled commands")
    }
}
