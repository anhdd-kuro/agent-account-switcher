import Foundation

@main
struct ProviderTests {
    static func main() throws {
        let preferences = [
            #"{"loggedIn":true,"authMethod":"claude.ai","email":"tester@example.com","orgId":"demo-org","subscriptionType":"max"}"#,
            #"{"loggedIn":true,"authMethod":"api_key"}"#
        ]
        let subscription = try ClaudeCLI.parseAuthStatus(CommandResult(status: 0, output: preferences[0])).get()
        precondition(subscription?.email == "tester@example.com" && subscription?.plan == "Claude Max")
        precondition(ClaudeUsageImport.account(fromAuthStatus: Data(preferences[0].utf8)) == .personal)
        precondition(ClaudeUsageImport.account(fromAuthStatus: Data(preferences[1].utf8)) == nil)
        precondition(ClaudeUsageImport.account(fromAuthStatus: Data(#"{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"team"}"#.utf8)) == .team)
        precondition(ClaudeUsageImport.Account(subscription: "Claude Team") == .team)
        precondition(ClaudeUsageImport.Account(subscription: "Claude Enterprise") == nil)
        let apiKey = try ClaudeCLI.parseAuthStatus(CommandResult(status: 0, output: preferences[1])).get()
        precondition(apiKey?.title == "Claude Code" && apiKey?.plan == "API key")

        let signedOut = try ClaudeCLI.parseAuthStatus(CommandResult(status: 1, output: #"{"loggedIn":false}"#)).get()
        precondition(signedOut == nil)
        if case .success = ClaudeCLI.parseAuthStatus(CommandResult(status: 0, output: #"{"loggedIn":false}"#)) {
            preconditionFailure("An inconsistent command result must not report a session.")
        }
        if case .success = ClaudeCLI.parseAuthStatus(CommandResult(status: 2, output: preferences[0])) {
            preconditionFailure("A failed command must not report a session.")
        }
        if case .success = ClaudeCLI.parseAuthStatus(CommandResult(status: 1, output: "not JSON")) {
            preconditionFailure("An unreadable response must not be mistaken for signing out.")
        }

        try testClaudeStatusline()
        try testClaudeUsageImport()
        try testClaudeQuotaRefresh()
        testClaudeQuotaVisibility()
        testClaudeQuotaConfigDefaults()
        try testClaudeProfileSelection()
        try testClaudeTerminalProfile()
        try testClaudeProfileLaunch()
        try testOpenCodeUsage()
        try testAntigravityUsage()
        print("Provider status tests passed.")
    }

    private static func testClaudeQuotaRefresh() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = root.appendingPathComponent("claude")
        let script = #"""
        #!/bin/sh
        case "$1" in
            --version) echo '2.1.332 (Claude Code)' ;;
            auth) printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"example@example.com","orgId":"demo","subscriptionType":"team"}' ;;
            -p)
                [ "$2" = "--safe-mode" ] || exit 1
                read -r first && read -r second || exit 1
                case "$second" in *'"get_usage"'*'"skip_behaviors":true'*) ;; *) exit 1 ;; esac
                printf '%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"1","response":{}}}' '{"type":"control_response","response":{"subtype":"success","request_id":"2","response":{"rate_limits":{"five_hour":null,"seven_day":{"utilization":100,"resets_at":null}}}}}'
                ;;
            *) exit 1 ;;
        esac
        """#
        try Data(script.replacingOccurrences(of: "2.1.332", with: "2.1.331").utf8).write(to: cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        precondition(!ClaudeCLI.canReadQuota(using: cli.path))
        try Data(script.utf8).write(to: cli)
        precondition(ClaudeCLI.canReadQuota(using: cli.path))
        let reading = try ClaudeCLI.readQuota(using: cli.path, account: .team, directory: root,
                                              expectedIdentity: "example@example.com:demo").get()
        precondition(reading.weekly?.remainingPercent == 0 && reading.fiveHour == nil)
        try ClaudeUsageImport.store(reading, for: .team, directory: root)
        precondition(ClaudeUsageImport.latest(for: .team, directory: root) == reading)
        for (account, identity) in [(ClaudeUsageImport.Account.team, "different"), (.personal, "example@example.com:demo")] {
            if case .success = ClaudeCLI.readQuota(using: cli.path, account: account, directory: root, expectedIdentity: identity) {
                preconditionFailure("Quota must match the saved profile.")
            }
        }

        // Personal can share a large transcript directory through a symlink.
        let history = root.appendingPathComponent("shared history", isDirectory: true)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: false)
        try Data("fixture".utf8).write(to: history.appendingPathComponent("session.jsonl"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("projects"), withDestinationURL: history)
        let personalCLI = #"""
        #!/bin/sh
        history="$CLAUDE_CONFIG_DIR/projects"
        case "$1" in
            auth)
                /bin/cat "$history/session.jsonl" >/dev/null || exit 1
                printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"example@example.com","orgId":"demo","subscriptionType":"max"}'
                ;;
            -p)
                [ "$2" = "--safe-mode" ] || exit 1
                # Fail immediately if /usage could scan history and time out.
                if /bin/ls "$history/" >/dev/null || /bin/cat "$history/session.jsonl" >/dev/null; then exit 1; fi
                printf '%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"1","response":{}}}' '{"type":"control_response","response":{"subtype":"success","request_id":"2","response":{"rate_limits":{"seven_day":{"utilization":1}}}}}'
                ;;
            *) exit 1 ;;
        esac
        """#
        try Data(personalCLI.utf8).write(to: cli)
        let personal = try ClaudeCLI.readQuota(using: cli.path, account: .personal, directory: root,
                                               expectedIdentity: "example@example.com:demo").get()
        precondition(personal.fiveHour == nil && personal.weekly?.remainingPercent == 99)
        let folder = try ClaudeCLI.readFolder(using: cli.path, directory: root).get()
        precondition(folder?.account.plan == "Claude Max" && folder?.usage?.weekly?.remainingPercent == 99)
        let expired = ClaudeFolderAccount(account: folder!.account, usage: .init(
            fiveHour: .init(remainingPercent: 10, resetAt: Date(timeIntervalSinceNow: -1)), weekly: nil, observedAt: Date()))
        precondition(expired.currentUsage() == nil)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let live = Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"2","response":{"rate_limits":{"five_hour":{"utilization":22.4,"resets_at":"2099-01-01T00:00:00.5+00:00"},"seven_day":{"utilization":5,"resets_at":"2001-01-01T00:00:00Z"}}}}}"#.utf8)
        let reply = ClaudeUsageImport.controlReading(from: live, requestID: "2", now: now)
        precondition(reply?.fiveHour?.remainingPercent == 78 && reply?.weekly == nil)
        precondition(ClaudeUsageImport.controlReading(from: live, requestID: "1", now: now) == nil)
    }

    private static func testOpenCodeUsage() throws {
        let payload = #"{"data":{"go":{"rolling":{"percent":12.4,"limited":false,"resetsAt":1800000000000},"weekly":{"percent":100,"limited":true,"resetsAt":1900000000000},"monthly":null},"budgets":[]}}"#
        let usage = OpenCodeUsage.parse(Data(payload.utf8))
        precondition(usage?.rolling?.remainingPercent == 88 && usage?.weekly?.remainingPercent == 0 && usage?.monthly == nil)
        let later = usage?.current(at: Date(timeIntervalSince1970: 1_850_000_000))
        precondition(later?.rolling == nil && later?.weekly != nil)
        precondition(OpenCodeUsage.parse(Data(#"{"data":{"go":null}}"#.utf8))?.isEmpty == true)
        precondition(OpenCodeUsage.parse(Data("offline".utf8)) == nil)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = root.appendingPathComponent("opencode")
        func install(status: String) throws {
            let script = "#!/bin/sh\ncase \"$1\" in\nservice) echo '\(status)' ;;\napi) echo run >> \"$0.api\"; echo '\(payload)' ;;\nesac\n"
            try Data(script.utf8).write(to: cli)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        }
        try install(status: "stopped")
        if case .success = OpenCodeCLI.readUsage(using: cli.path) { preconditionFailure("A stopped service must not be started") }
        precondition(!FileManager.default.fileExists(atPath: cli.path + ".api"))
        try install(status: "http://127.0.0.1:1")
        let read = try OpenCodeCLI.readUsage(using: cli.path).get()
        precondition(read == usage)
    }

    private static func testAntigravityUsage() throws {
        let payload = """
        {"status":"SUCCESS","command":{"data":{"groups":[
          {"id":"gemini-models","description":"Google Gemini Models","buckets":[
            {"id":"gemini-5h","window":"5h","remaining_fraction":0.88,"reset_time":"2027-01-01T00:00:00Z"},
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.5,"reset_time":"2027-01-10T00:00:00.500Z"}
          ]},
          {"id":"3p-models","description":"Claude and GPT models","buckets":[
            {"id":"3p-5h","window":"5h","remaining_fraction":0.95,"reset_time":"2027-01-01T00:00:00Z"}
          ]}
        ]}}}
        """
        let usage = AntigravityUsage.parse(Data(payload.utf8))
        precondition(usage?.groups.count == 2)
        precondition(usage?.groups[0].title == "Gemini" && usage?.groups[0].fiveHour?.remainingPercent == 88 && usage?.groups[0].weekly?.remainingPercent == 50)
        precondition(usage?.groups[1].title == "Claude & GPT" && usage?.groups[1].fiveHour?.remainingPercent == 95 && usage?.groups[1].weekly == nil)
        let later = usage?.current(at: Date(timeIntervalSince1970: 1_799_000_000)) // 2027-01-03
        precondition(later?.groups.count == 1 && later?.groups[0].fiveHour == nil && later?.groups[0].weekly?.remainingPercent == 50)
        precondition(AntigravityUsage.parse(Data(#"{"status":"ERROR"}"#.utf8)) == nil)
        precondition(AntigravityUsage.parse(Data(#"{"error":"unauthorized"}"#.utf8)) == nil)
        precondition(AntigravityUsage.parse(Data(#"{}"#.utf8)) == nil)
        precondition(AntigravityUsage.parse(Data(#"{"status":"SUCCESS"}"#.utf8)) == nil)
        precondition(AntigravityUsage.parse(Data(#"{"status":"SUCCESS","command":{"data":{"groups":[]}}}"#.utf8))?.isEmpty == true)
        let edgePayload = """
        {"status":"SUCCESS","command":{"data":{"groups":[
          {"id":"gemini-pro","display_name":"Gemini Pro","buckets":[
            {"window":"5_hour","remaining_fraction":0.95},
            {"window":"5_hour","remaining_fraction":0.25},
            {"window":"7_day","remaining_fraction":50},
            {"window":"7 day","remaining_fraction":0.6}
          ]},
          {"id":"gemini-flash","display_name":"Flash","buckets":[
            {"window":"5hr","remaining_fraction":0.7}
          ]}
        ]}}}
        """
        let edge = AntigravityUsage.parse(Data(edgePayload.utf8))
        precondition(edge?.groups.count == 2)
        precondition(edge?.groups[0].title == "Gemini Pro" && edge?.groups[0].fiveHour?.remainingPercent == 25 && edge?.groups[0].weekly?.remainingPercent == 60)
        precondition(edge?.groups[1].title == "Flash" && edge?.groups[1].barPrefix == "F" && edge?.groups[1].fiveHour?.remainingPercent == 70)
        precondition(AntigravityAccount.defaultLabel(for: URL(fileURLWithPath: "/Users/example/.gemini-work")) == "Work")
        precondition(AntigravityAccount.defaultLabel(for: URL(fileURLWithPath: "/Users/example/.gemini_02")) == "02")
        precondition(AntigravityAccount.defaultLabel(for: URL(fileURLWithPath: "/Users/example/custom-agy")) == "custom-agy")
        precondition(AntigravityAccount(id: AntigravityAccount.defaultID, title: "Antigravity", folderPath: nil).menuBarBadge == "A")
        precondition(AntigravityAccount(id: "/u/.gemini-01", title: "01", folderPath: "~/.gemini-01").menuBarBadge == "1")
        precondition(AntigravityAccount(id: "/u/.gemini-02", title: "02", folderPath: "~/.gemini-02").menuBarBadge == "2")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let workFolder = root.appendingPathComponent(".gemini-work", isDirectory: true)
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = root.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        if [ "$HOME" = "\(FileManager.default.homeDirectoryForCurrentUser.path)" ]; then
          echo 'warning: {not json}' >&2
          echo '\(payload.replacingOccurrences(of: "\n", with: ""))'
        elif [ -L "$HOME/.gemini" ]; then
          echo 'warning: starting up' >&2
          echo 'Error: Please sign in to view account usage.' >&2
          exit 1
        else
          echo 'unexpected HOME' >&2
          exit 2
        fi
        """
        try Data(script.utf8).write(to: cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let results = AntigravityCLI.readAll(using: cli.path, folders: [workFolder])
        precondition(results.count == 2)
        let firstRead = try results[0].result.get()
        precondition(firstRead == usage)
        if case .failure(let error) = results[1].result {
            precondition(error.localizedDescription == "Sign in with agy to read usage" && error.clearsCachedUsage)
        } else {
            preconditionFailure("Expected signed-out message for extra profile")
        }
    }

    private static func testClaudeTerminalProfile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let rc = root.appendingPathComponent(".zshrc")
        let original = "export TEST_SETTING=original"
        try Data(original.utf8).write(to: rc)
        try ClaudeTerminalProfile.setLinked(true, in: rc)
        let linked = try String(contentsOf: rc, encoding: .utf8)
        try ClaudeTerminalProfile.setLinked(true, in: rc)
        let linkedAgain = try String(contentsOf: rc, encoding: .utf8)
        precondition(linkedAgain == linked && linked.hasPrefix(original + "\n"))
        let launcher = root.appendingPathComponent("claude")
        try Data("#!/bin/sh\nprintf '%s\\n' \"${CLAUDE_CONFIG_DIR-unset}\" \"$*\"\n".utf8).write(to: launcher)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        let fakeDefaults = root.appendingPathComponent("defaults")
        try Data("#!/bin/sh\ncase \"$3\" in\nclaudeTerminalProfileEnabled) echo 1;;\nclaudeSelectedDirectory) /bin/cat \"$HOME/selected\";;\nesac\n".utf8).write(to: fakeDefaults)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeDefaults.path)
        let testRC = linked.replacingOccurrences(of: "/usr/bin/defaults", with: CodexCommands.shellEscaped(fakeDefaults.path))
        // A shell integration such as cmux owns `claude` before and after the link; the hook must still apply.
        func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
        let wrapper = "function claude { command claude \"$@\"; }\n"
        let command = wrapper + testRC + wrapper + #"""
        run() { _ai_account_switcher_claude_profile "$1" "$1" "$1"; eval "$1"; }
        print -r -- "$HOME/team profile" > "$HOME/selected"
        run 'claude auth status'
        print -r -- "$HOME/.claude" > "$HOME/selected"
        run 'claude auth status'
        print -r -- "$HOME/team profile" > "$HOME/selected"
        run 'CLAUDE_CONFIG_DIR="$HOME/pinned" claude auth status'
        export CLAUDE_CONFIG_DIR="$HOME/exported"
        run 'claude auth status'
        """#
        let result = ProcessRunner.run("/bin/zsh", ["-f", "-c", command],
                                       environment: ["HOME": root.path, "PATH": "\(root.path):/usr/bin:/bin"])
        precondition(result.status == 0, result.output)
        precondition(result.output.split(separator: "\n").map(String.init) ==
            ["\(root.path)/team profile", "auth status", "unset", "auth status", "\(root.path)/pinned", "auth status",
             "\(root.path)/exported", "auth status"], result.output)
        try Data((original + ClaudeTerminalProfile.legacyBlocks[0]).utf8).write(to: rc)
        try ClaudeTerminalProfile.setLinked(true, in: rc)
        let contents1 = try read(rc)
        precondition(contents1 == linked)
        try Data((original + ClaudeTerminalProfile.legacyBlocks[0]).utf8).write(to: rc)
        try ClaudeTerminalProfile.setLinked(false, in: rc)
        let contents2 = try read(rc)
        precondition(contents2 == original)
        try ClaudeTerminalProfile.upgradeLegacyLink(in: rc)
        let contents3 = try read(rc)
        precondition(contents3 == original)
        try Data((original + ClaudeTerminalProfile.legacyBlocks[0]).utf8).write(to: rc)
        try ClaudeTerminalProfile.upgradeLegacyLink(in: rc)
        let contents4 = try read(rc)
        precondition(contents4 == linked)
        try ClaudeTerminalProfile.setLinked(false, in: rc)
        let unlinked = try String(contentsOf: rc, encoding: .utf8)
        precondition(unlinked == original)
    }

    private static func testClaudeProfileLaunch() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let cli = root.appendingPathComponent("Claude's executable")
        let fixture = #"""
        #!/bin/sh
        printf '%s\n' "${CLAUDE_CONFIG_DIR-default}" "${ANTHROPIC_API_KEY-cleared}" "$#"
        """#
        try Data(fixture.utf8).write(to: cli)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let home = files.homeDirectoryForCurrentUser
        let profiles = [home.appendingPathComponent(".claude"), root.appendingPathComponent("Personal's config")]
        for (index, profile) in profiles.enumerated() {
            let directory = root.appendingPathComponent("launch-\(index)")
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            let script = directory.appendingPathComponent("Claude profile.command")
            let environment = ClaudeCLI.cliEnvironment(executable: cli.path, configurationDirectory: profile)
            let contents = ClaudeCLI.terminalScript(executable: cli.path, arguments: [], environment: environment)
            try Data(contents.utf8).write(to: script)
            let result = ProcessRunner.run("/bin/zsh", ["-f", script.path], environment: [
                "CLAUDE_CONFIG_DIR": "/wrong-profile", "ANTHROPIC_API_KEY": "fixture-override"
            ])
            let expected = index == 0 ? "default" : profile.path
            precondition(result.status == 0 && result.output == "\(expected)\ncleared\n0\n")
            precondition(!files.fileExists(atPath: directory.path))
        }
    }

    private static func testClaudeProfileSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let personal = root.appendingPathComponent("personal profile", isDirectory: true)
        let team = root.appendingPathComponent("team", isDirectory: true)
        let executable = root.appendingPathComponent("claude-fixture")
        let source = #"""
        #!/bin/sh
        case "$CLAUDE_CONFIG_DIR" in
            */"personal profile") printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"max"}' ;;
            */team) printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"team"}' ;;
            *) printf '%s\n' '{"loggedIn":true,"authMethod":"oauth_token"}' ;;
        esac
        """#
        try Data(source.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let personalAccount = try ClaudeCLI.authStatus(using: executable.path, configurationDirectory: personal).get()!
        let teamAccount = try ClaudeCLI.authStatus(using: executable.path, configurationDirectory: team).get()!
        let unsignedProfile = try ClaudeCLI.authStatus(using: executable.path, configurationDirectory: root).get()
        precondition(unsignedProfile == nil)
        let controller = ClaudeController()
        controller.selectConfiguration(personal, verified: personalAccount)
        precondition(controller.configurationDirectory == personal && controller.active?.plan == "Claude Max")
        controller.selectConfiguration(team, verified: teamAccount)
        precondition(controller.configurationDirectory == team && controller.active?.plan == "Claude Team")

        let suite = "ClaudeProfiles-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.rememberClaudeDirectory(personal, for: .personal)
        preferences.rememberClaudeDirectory(team, for: .team)
        preferences.selectedClaudeDirectory = personal
        precondition(AppPreferences(defaults: defaults).selectedClaudeDirectory == personal)
        precondition(preferences.savedClaudeDirectory(for: .team) == team)
        preferences.rememberClaudeDirectory(personal, for: .team)
        precondition(preferences.savedClaudeDirectory(for: .personal) == nil)
    }

    private static func testClaudeQuotaConfigDefaults() {
        typealias Account = ClaudeUsageImport.Account
        let home = URL(fileURLWithPath: "/test/home", isDirectory: true)
        let native = home.appendingPathComponent(".claude", isDirectory: true)
        let work = home.appendingPathComponent(".claude-team", isDirectory: true)
        precondition(Account.team.defaultConfigDirectory(active: .team, current: native, home: home) == native)
        precondition(Account.personal.defaultConfigDirectory(active: .team, current: native, home: home).lastPathComponent == ".claude-personal")
        precondition(Account.team.defaultConfigDirectory(active: .personal, current: native, home: home) == work)
        precondition(Account.team.defaultConfigDirectory(active: .team, current: work, home: home) == work)
        precondition(Account.personal.defaultConfigDirectory(active: .team, current: work, home: home) == native)
    }

    private static func testClaudeQuotaVisibility() {
        let suite = "ClaudeQuotaVisibility-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        precondition(preferences.showsClaudeQuotaInMenuBar(.personal, isKnown: true))
        precondition(!preferences.showsClaudeQuotaInMenuBar(.team, isKnown: false))
        preferences.setClaudeQuotaInMenuBar(true, for: .team)
        precondition(preferences.showsClaudeQuotaInMenuBar(.team, isKnown: false))
        preferences.setClaudeQuotaInMenuBar(false, for: .personal)
        precondition(!preferences.showsClaudeQuotaInMenuBar(.personal, isKnown: true))
        precondition(preferences.showsCodexQuotaInMenuBar("a@example.com"), "every saved Codex account shows by default")
        preferences.setCodexQuotaInMenuBar(false, for: "A@example.com")
        precondition(!preferences.showsCodexQuotaInMenuBar("a@example.com") && preferences.showsCodexQuotaInMenuBar("b@example.com"))
        preferences.setCodexQuotaInMenuBar(true, for: "a@example.com")
        precondition(preferences.showsCodexQuotaInMenuBar("a@example.com"))
    }

    private static func testClaudeStatusline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let observed = Date(timeIntervalSince1970: 1_700_000_000)
        let payload = Data(#"{"transcript_path":"private-path","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1700000900},"seven_day":{"used_percentage":41,"resets_at":1700300000}}}"#.utf8)
        let input = root.appendingPathComponent("input")
        let output = root.appendingPathComponent("output")
        let cache = root.appendingPathComponent("nested/cache.json")
        try payload.write(to: input)
        try Data().write(to: output)
        let read = try FileHandle(forReadingFrom: input)
        let write = try FileHandle(forWritingTo: output)
        try ClaudeStatusline.capture(input: read, output: write, forward: true, cache: cache, now: observed)
        try read.close()
        try write.close()

        let forwarded = try Data(contentsOf: output)
        precondition(forwarded == payload)
        let stored = try String(contentsOf: cache, encoding: .utf8)
        precondition(!stored.contains("private-path"))
        let reading = ClaudeStatusline.latest(now: observed, cache: cache)
        precondition(reading?.fiveHour?.remainingPercent == 77)
        precondition(reading?.weekly?.remainingPercent == 59)
        let expiredFiveHour = ClaudeStatusline.latest(now: observed.addingTimeInterval(900), cache: cache)
        precondition(expiredFiveHour?.fiveHour == nil && expiredFiveHour?.weekly != nil)
        precondition(ClaudeStatusline.latest(now: observed.addingTimeInterval(7 * 3600), cache: cache) == nil)
        let partial = Data(#"{"rate_limits":{"five_hour":{"used_percentage":true},"seven_day":{"used_percentage":60}}}"#.utf8)
        let partialReading = ClaudeStatusline.reading(from: partial, now: observed)
        precondition(partialReading?.fiveHour == nil && partialReading?.weekly?.remainingPercent == 40)
        precondition(ClaudeStatusline.reading(from: Data(#"{"rate_limits":{}}"#.utf8), now: observed) == nil)

        let target = root.appendingPathComponent("settings-target.json")
        let settings = root.appendingPathComponent("settings.json")
        let executable = "/Applications/AI Account's Switcher.app/Contents/MacOS/CodexAccountSwitcher"
        let original = #"{"theme":"dark","statusLine":{"type":"command","command":"cat # keep this comment","padding":2}}"#
        try Data(original.utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: target)
        try ClaudeStatusline.connect(executable: executable, settings: settings)
        _ = try FileManager.default.destinationOfSymbolicLink(atPath: settings.path)
        let permissions = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        precondition(permissions == 0o640)
        precondition(ClaudeStatusline.isConnected(executable: executable, settings: settings))
        let configuration = try Data(contentsOf: settings)
        let decoded = try JSONSerialization.jsonObject(with: configuration) as? [String: Any]
        let statusline = decoded?["statusLine"] as? [String: Any]
        precondition(decoded?["theme"] as? String == "dark")
        precondition(statusline?["padding"] as? Int == 2)
        let command = statusline?["command"] as? String ?? ""
        precondition(command.contains("--claude-statusline-forward; else /bin/cat; fi | (\ncat # keep this comment\n)"))
        precondition(command.contains("Account'\\''s"))
        let backup = target.appendingPathExtension("ai-account-switcher-backup")
        let backupPermissions = try FileManager.default.attributesOfItem(atPath: backup.path)[.posixPermissions] as? Int
        precondition(backupPermissions == 0o600)
        let backupContents = try Data(contentsOf: backup)
        precondition(backupContents == Data(original.utf8))

        let child = Process()
        let captured = Pipe()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", command]
        child.standardInput = try FileHandle(forReadingFrom: input)
        child.standardOutput = captured
        try child.run()
        let whenHelperIsMissing = captured.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        precondition(child.terminationStatus == 0 && whenHelperIsMissing == payload)

        try ClaudeStatusline.connect(executable: executable, settings: settings)
        let connectedAgain = try Data(contentsOf: settings)
        precondition(configuration == connectedAgain)
        let moved = "/Elsewhere/AI Account Switcher.app/Contents/MacOS/CodexAccountSwitcher"
        try ClaudeStatusline.connect(executable: moved, settings: settings)
        precondition(ClaudeStatusline.isConnected(executable: moved, settings: settings))

        let legacy = "'/Old/App.app/Contents/MacOS/CodexAccountSwitcher' --claude-statusline-forward | (\ncat # keep this comment\n)"
        let legacySettings: [String: Any] = ["theme": "dark", "statusLine": ["type": "command", "command": legacy, "padding": 2]]
        try JSONSerialization.data(withJSONObject: legacySettings).write(to: target)
        try ClaudeStatusline.connect(executable: moved, settings: settings)
        let migrated = try Data(contentsOf: settings)
        let migratedSettings = try JSONSerialization.jsonObject(with: migrated) as? [String: Any]
        let migratedCommand = (migratedSettings?["statusLine"] as? [String: Any])?["command"] as? String
        precondition(migratedCommand?.contains("/Old/") == false)
        try ClaudeStatusline.disconnect(executable: moved, settings: settings)
        let unwrapped = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]
        let restored = unwrapped?["statusLine"] as? [String: Any]
        precondition(restored?["command"] as? String == "cat # keep this comment")
        precondition(restored?["padding"] as? Int == 2)
        precondition(unwrapped?["theme"] as? String == "dark")
        let unchangedBackup = try Data(contentsOf: backup)
        precondition(unchangedBackup == backupContents)

        let newSettings = root.appendingPathComponent("fresh/settings.json")
        try ClaudeStatusline.connect(executable: executable, settings: newSettings)
        let defaultPermissions = try FileManager.default.attributesOfItem(atPath: newSettings.path)[.posixPermissions] as? Int
        precondition(defaultPermissions == 0o600)
        precondition(ClaudeStatusline.isConnected(executable: executable, settings: newSettings))
        try ClaudeStatusline.disconnect(executable: executable, settings: newSettings)
        let clean = try JSONSerialization.jsonObject(with: Data(contentsOf: newSettings)) as? [String: Any]
        precondition(clean?["statusLine"] == nil)
    }

    private static func testClaudeUsageImport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appendingPathComponent("usage", isDirectory: true)
        let observed = Date(timeIntervalSince1970: 1_700_000_000)
        let personal = Data("""
            {"type":"system","subtype":"init"}
            {"type":"assistant","message":{"content":[{"text":"private-message"}]},"usage_report":{"rate_limits":{"limits":[{"kind":"weekly_scoped","percent":96},{"kind":"weekly_all","percent":99,"scope":{"surface":{"display_name":"Claude Code"}}},{"kind":"session","percent":23.5,"resets_at":"2023-11-14T22:28:20.250Z"},{"kind":"weekly_all","percent":41,"resets_at":"2023-11-18T09:33:20Z"}]}}}
            {"type":"result","result":"private-result"}
            """.utf8)
        let team = Data("""
            {"type":"assistant","usage_report":{"rate_limits":{"limits":[null,{"kind":"session","percent":true},{"kind":"session","percent":30,"resets_at":"unknown"},{"kind":"session","percent":15,"resets_at":"2023-11-14T22:13:19Z"},{"kind":"weekly_all","percent":62,"resets_at":null}]}}}
            """.utf8)
        let noQuota = Data(#"{"type":"assistant","usage_report":{"rate_limits":null}}"#.utf8)

        func capture(_ report: Data, account: ClaudeUsageImport.Account) throws -> Bool {
            let path = root.appendingPathComponent("stream.jsonl")
            try report.write(to: path)
            let input = try FileHandle(forReadingFrom: path)
            defer { try? input.close() }
            return try ClaudeUsageImport.capture(input: input, account: account, directory: cache, now: observed)
        }

        let storedPersonal = try capture(personal, account: .personal)
        let storedTeam = try capture(team, account: .team)
        precondition(storedPersonal && storedTeam)
        let personalReading = ClaudeUsageImport.latest(for: .personal, now: observed, directory: cache)
        let teamReading = ClaudeUsageImport.latest(for: .team, now: observed, directory: cache)
        precondition(personalReading?.fiveHour?.remainingPercent == 77 && personalReading?.weekly?.remainingPercent == 59)
        precondition(personalReading?.fiveHour?.resetAt == observed.addingTimeInterval(900.25))
        precondition(personalReading?.weekly?.resetAt == observed.addingTimeInterval(300_000))
        precondition(teamReading?.fiveHour == nil && teamReading?.weekly?.remainingPercent == 38)
        let afterSessionReset = ClaudeUsageImport.latest(for: .personal, now: observed.addingTimeInterval(900.25), directory: cache)
        precondition(afterSessionReset?.fiveHour == nil && afterSessionReset?.weekly?.remainingPercent == 59)
        precondition(ClaudeUsageImport.latest(for: .team, now: observed.addingTimeInterval(7 * 3600), directory: cache) == nil)

        let storedPath = cache.appendingPathComponent("personal.json")
        let stored = try Data(contentsOf: storedPath)
        let storedFields = try JSONSerialization.jsonObject(with: stored) as? [String: Any]
        precondition(Set(storedFields?.keys.map { $0 } ?? []) == Set(["observedAt", "fiveHour", "weekly"]))
        precondition(!String(decoding: stored, as: UTF8.self).contains("private"))
        let permissions = try FileManager.default.attributesOfItem(atPath: storedPath.path)[.posixPermissions] as? Int
        precondition(permissions == 0o600)

        let rejected = try capture(noQuota, account: .personal)
        precondition(!rejected)
        precondition(ClaudeUsageImport.latest(for: .personal, now: observed, directory: cache) == personalReading)
        precondition(ClaudeUsageImport.reading(from: personal + Data([10]) + noQuota, now: observed) == nil)
        precondition(ClaudeUsageImport.reading(from: personal + Data(repeating: 10, count: 1024 * 1024), now: observed) == nil)
        precondition(ClaudeUsageImport.runIfRequested(arguments: ["--unrelated"]) == nil)
    }
}
