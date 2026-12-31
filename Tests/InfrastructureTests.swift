import Foundation

@main
struct InfrastructureTests {
    private static var failures: [String] = []
    private static var assertionCount = 0

    static func main() throws {
        testRefreshPolicy()
        try testComputerUsePluginDiscovery()
        testProcessRunner()
        testAgentSessionEnvironment()
        try testConfigFolders()
        testConcurrentMap()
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

    private static func testAgentSessionEnvironment() {
        let inherited = ["CODEX_HOME": "/tmp/work", "CODEX_THREAD_ID": "1", "T3CODE_THREAD_ID": "2", "CLAUDE_CONFIG_DIR": "/tmp/claude",
                         "CODEX_ACCOUNT_SWITCHER_SHOW_PANEL": "1", "HOME": "/tmp", "PATH": "/bin"]
        expect(AgentSessionEnvironment.inheritedKeys(in: inherited) == ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "CODEX_THREAD_ID", "T3CODE_THREAD_ID"],
               "an agent launch should not redirect the app to the agent's account")
        expect(AgentSessionEnvironment.inheritedKeys(in: ["CODEX_HOME": "/tmp/custom", "HOME": "/tmp"]).isEmpty,
               "a deliberate CODEX_HOME outside an agent session should be kept")
        setenv("CODEX_THREAD_ID", "1", 1)
        setenv("CODEX_HOME", "/tmp/work", 1)
        AgentSessionEnvironment.clear()
        expect(ProcessInfo.processInfo.environment["CODEX_HOME"] == nil, "clearing should affect later environment reads")
    }

    private static func testConfigFolders() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        for name in [".codex", ".codex_work", ".codex-01", ".codex-other", ".claude-personal", ".gemini", ".gemini-work", ".gemini_02", "custom"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data().write(to: home.appendingPathComponent(".codex-02"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".codex-personal"), withDestinationURL: home.appendingPathComponent(".codex"))
        func names(_ provider: ConfigFolders.Provider, manual: [URL] = []) -> [String] {
            ConfigFolders.all(provider, manual: manual, excluding: [home.appendingPathComponent(".codex")], home: home).map(\.lastPathComponent)
        }
        expect(names(.codex) == [".codex_work", ".codex-01"], "only usual folder names load, without files or links to the default home")
        expect(names(.claude) == [".claude-personal"], "each provider has its own prefix")
        expect(ConfigFolders.all(.antigravity, manual: [], excluding: [home.appendingPathComponent(".gemini")], home: home).map(\.lastPathComponent)
               == [".gemini-work", ".gemini_02"], "antigravity discovers .gemini profile folders")
        let custom = ConfigFolders.expand("~/custom", home: home)!
        expect(names(.codex, manual: [custom, home.appendingPathComponent(".codex_work"), home.appendingPathComponent("missing")])
            == [".codex_work", ".codex-01", "custom"], "manual folders are added once and must exist")
        expect(ConfigFolders.expand("relative/path") == nil && ConfigFolders.expand("") == nil, "config folders need a full path")

        let suite = "ConfigFolderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.setConfigFolders([custom], for: .codex)
        expect(preferences.configFolders(.codex) == [custom] && preferences.configFolders(.claude).isEmpty, "manual folders are saved per provider")
        expect(!preferences.showsOpenCodeInMenuBar, "OpenCode stays off the menu bar until enabled")
        expect(!preferences.showsAntigravityInMenuBar(id: "default"), "Antigravity stays off the menu bar until enabled")
        preferences.setAntigravityInMenuBar(true, for: "default")
        expect(preferences.showsAntigravityInMenuBar(id: "default"), "Antigravity menu bar toggle persists per profile")
    }

    private static func testConcurrentMap() {
        // Each of the first two items waits for the other, so running them in turn would time out.
        let arrived = [DispatchSemaphore(value: 0), DispatchSemaphore(value: 0)]
        let met = [0, 1].concurrentMap(limit: RefreshPolicy.quotaLimit) { index -> Bool in
            arrived[index].signal()
            return arrived[1 - index].wait(timeout: .now() + 20) == .success
        }
        expect(met == [true, true], "blocking work should overlap")

        let lock = NSLock()
        let limit = RefreshPolicy.savedQuotaLimit(refreshingActive: true)
        expect(limit == 3 && RefreshPolicy.savedQuotaLimit(refreshingActive: false) == 4, "reserve a slot only for scheduled active reads")
        var running = 1 // Active account is still reading.
        var peak = 0
        let values = Array(0..<12).concurrentMap(limit: limit) { value -> Int in
            lock.lock(); running += 1; peak = max(peak, running); lock.unlock()
            usleep(2_000)
            lock.lock(); running -= 1; lock.unlock()
            return value * 2
        }
        expect(values == (0..<12).map { $0 * 2 } && peak <= 4, "results keep their order and the limit holds")
        expect([Int]().concurrentMap(limit: RefreshPolicy.quotaLimit) { $0 }.isEmpty, "an empty list needs no work")
    }

    private static func testProcessRunner() {
        let environment = ProcessInfo.processInfo.environment
        let success = ProcessRunner.run("/bin/echo", ["healthy"], environment: environment, timeout: 2)
        expect(success.status == 0 && success.output.contains("healthy"), "process runner should capture successful output")
        let timeout = ProcessRunner.run("/bin/sleep", ["2"], environment: environment, timeout: 0.1)
        expect(timeout.status == 124 && timeout.output.contains("timed out"), "process runner should terminate stalled commands")
    }
}
