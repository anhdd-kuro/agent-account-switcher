import Foundation

@main
struct CodexTests {
    static var assertions = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        if !condition() { fatalError(message) }
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        testStatusParsing()
        try await testAppServer(in: root)
        try testBundledCodexPath(root.appendingPathComponent("Resources"))
        testConfirmation()
        testPresentation()
        testPreferences()
        testUsageCache()
        try testResetBalanceCache()
        print("Codex tests passed (\(assertions) assertions).")
    }

    static func testUsageCache() {
        let suite = "CodexUsageCacheTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Could not isolate quota preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        func account(_ email: String, plan: String = "Plus", active: Bool) -> CodexAccount {
            CodexAccount(selector: "", email: email, plan: plan, fiveHourUsage: "-", weeklyUsage: "-",
                         fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "-", isActive: active)
        }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let saved = account("personal@example.com", active: true)
        let inactive = account("Personal@example.com", active: false)
        let other = account("other@example.com", active: true)
        let cache = CodexUsageCache(defaults: defaults, scope: "test")
        let usage = DirectUsageSnapshot(
            fiveHour: .init(remainingPercent: 19, resetAt: now.addingTimeInterval(60)),
            weekly: .init(remainingPercent: 53, resetAt: nil),
            planType: "plus"
        )
        cache.record(usage, for: inactive, at: now)
        expect(cache.snapshots(for: [inactive], at: now).isEmpty, "an inactive row cannot populate the quota cache")

        cache.record(usage, for: saved, at: now)
        let reopened = CodexUsageCache(defaults: defaults, scope: "test")
        expect(reopened.snapshots(for: [saved], at: now).isEmpty, "active rows need live quota")
        expect(reopened.snapshots(for: [other, inactive], at: now) == [inactive.email: usage],
               "quota survives a restart and follows its verified account across a switch")
        expect(reopened.snapshots(for: [saved, inactive], at: now).isEmpty,
               "duplicated case-insensitive emails must not share saved quota")
        let changedPlan = account(saved.email, plan: "Business", active: false)
        expect(reopened.snapshots(for: [changedPlan], at: now).isEmpty, "another plan does not inherit a saved quota")
        expect(CodexUsageCache(defaults: defaults, scope: "other").snapshots(for: [inactive], at: now).isEmpty,
               "another Codex configuration does not inherit a saved quota")

        let shortExpired = reopened.snapshots(for: [inactive], at: now.addingTimeInterval(60))[inactive.email]
        expect(shortExpired?.fiveHourReported == false && shortExpired?.weeklyReported == true,
               "only the expired quota window disappears at its reset")
        expect(reopened.snapshots(for: [inactive], at: now.addingTimeInterval(7 * 24 * 60 * 60)).isEmpty,
               "a limit without a reset time expires after one window")
        let savedDomain = defaults.persistentDomain(forName: suite) ?? [:]
        let emailBytes = Data(saved.email.utf8)
        expect(savedDomain.count == 1 && savedDomain.allSatisfy { key, value in
            !key.contains(saved.email) && (value as? Data)?.range(of: emailBytes) == nil
        }, "saved quota contains no raw account email")
    }

    static func testResetBalanceCache() throws {
        let suite = "CodexResetBalanceCacheTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Could not isolate reset preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        func account(_ email: String, plan: String = "Plus", active: Bool) -> CodexAccount {
            CodexAccount(selector: "", email: email, plan: plan, fiveHourUsage: "-", weeklyUsage: "-",
                         fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "-", isActive: active)
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let personal = account("personal@example.com", active: true)
        let inactive = account("Personal@example.com", active: false)
        let team = account("team@example.com", plan: "Business", active: true)
        let creditExpiry = now.addingTimeInterval(60)
        let credit = ResetCredit(id: "private-credit-id", title: "Account reset", resetType: "codexRateLimits",
                                 status: "available", grantedAt: nil, expiresAt: creditExpiry)
        let verified = ResetCreditsSnapshot(availableCount: 4, credits: [credit], lastUpdatedText: "just now", lastError: nil)
        let unreported = ResetCreditsSnapshot(availableCount: nil, credits: [credit], lastUpdatedText: "never", lastError: nil)
        let unavailable = ResetCreditsSnapshot(availableCount: 0, credits: [], lastUpdatedText: "never", lastError: "Unavailable")
        let cache = CodexResetBalanceCache(defaults: defaults, scope: "test-scope")
        cache.record(verified, for: inactive, at: now)
        cache.record(unreported, for: personal, at: now)
        cache.record(unavailable, for: personal, at: now)
        expect(cache.balances(for: [team, inactive], at: now).isEmpty,
               "inactive, unreported and failed results cannot populate the balance cache")

        cache.record(verified, for: personal, at: now)
        let reopened = CodexResetBalanceCache(defaults: defaults, scope: "test-scope")
        let expected = CodexResetBalance(count: 4, observedAt: now, validUntil: creditExpiry)
        expect(reopened.balances(for: [team, inactive], at: now) == [inactive.email: expected],
               "Personal retains its verified balance while Team is active")
        expect(reopened.balances(for: [personal], at: now).isEmpty, "the active row always requires live credits")
        expect(reopened.balances(for: [personal, inactive], at: now).isEmpty, "ambiguous email identities must not share balances")
        let changedPlan = account(inactive.email, plan: "Business", active: false)
        expect(reopened.balances(for: [changedPlan], at: now).isEmpty, "another plan does not inherit a balance")
        expect(CodexResetBalanceCache(defaults: defaults, scope: "other").balances(for: [inactive], at: now).isEmpty,
               "another Codex home does not inherit a balance")
        expect(reopened.balances(for: [inactive], at: now.addingTimeInterval(-1)).isEmpty, "future observations are hidden")

        let stored = defaults.persistentDomain(forName: suite) ?? [:]
        expect(stored.count == 1 && stored.keys.allSatisfy { !$0.contains(personal.email) && !$0.contains("test-scope") },
               "preference keys contain only hashed identity")
        guard let data = stored.values.first as? Data,
              let record = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            fatalError("Could not decode reset balance")
        }
        expect(Set(record.keys) == ["count", "observedAt", "validUntil"], "the cache stores only counts and timestamps")
        expect(reopened.balances(for: [inactive], at: creditExpiry).isEmpty, "first credit expiry invalidates the whole count")

        let zero = ResetCreditsSnapshot(availableCount: 0, credits: [], lastUpdatedText: "just now", lastError: nil)
        cache.record(zero, for: personal, at: now)
        expect(reopened.balances(for: [inactive], at: now)[inactive.email]?.count == 0, "an explicit zero is a known balance")
        expect(reopened.balances(for: [inactive], at: now.addingTimeInterval(86_400)).isEmpty,
               "a balance without credit expiry is hidden by the age limit")
        let dated = (1...3).map { day in
            ResetCredit(id: "credit-\(day)", title: "Account reset", resetType: "codexRateLimits", status: "available",
                        grantedAt: nil, expiresAt: now.addingTimeInterval(Double(day) * 3_600))
        }
        cache.record(ResetCreditsSnapshot(availableCount: 3, credits: dated.reversed(), lastUpdatedText: "just now", lastError: nil),
                     for: personal, at: now)
        let datedBalance = reopened.balances(for: [inactive], at: now)[inactive.email]
        expect(datedBalance?.count == 3 && datedBalance?.expiries == dated.compactMap(\.expiresAt),
               "every dated credit is kept in expiry order")
        let laterBalance = reopened.balances(for: [inactive], at: now.addingTimeInterval(3_600))[inactive.email]
        expect(laterBalance?.count == 2 && laterBalance?.expiries == Array(dated.compactMap(\.expiresAt).dropFirst()),
               "an expired credit drops out on its own")
        expect(reopened.balances(for: [inactive], at: now.addingTimeInterval(3 * 3_600)).isEmpty,
               "the balance ends when the last credit expires")
        cache.record(zero, for: personal, at: now)
        cache.record(.loginRequired, for: personal, at: now)
        expect(reopened.balances(for: [inactive], at: now).isEmpty, "login required invalidates an earlier balance")
        cache.record(verified, for: personal, at: now)
        cache.invalidate(for: personal)
        expect(reopened.balances(for: [inactive], at: now).isEmpty, "redemption can invalidate the earlier balance")
    }

    static func testStatusParsing() {
        let five: [String: Any] = ["usedPercent": 1, "windowDurationMins": 300, "resetsAt": 1_800_000_000]
        let week: [String: Any] = ["usedPercent": 17, "windowDurationMins": 10_080]
        let preferred: [String: Any] = ["primary": week, "secondary": five]
        let credit: [String: Any] = [
            "id": "fixture-credit", "resetType": "codexRateLimits", "status": "available",
            "title": "Rate-limit reset", "expiresAt": 1_800_000_000
        ]
        let status = CodexClient.parseStatus([
            "rateLimits": ["primary": ["usedPercent": 50, "windowDurationMins": 300]],
            "rateLimitsByLimitId": ["codex": preferred],
            "rateLimitResetCredits": ["availableCount": 2, "credits": [credit]]
        ], planType: "plus")
        guard case .success(let usage) = status.usage, case .success(let credits) = status.resets else {
            fatalError("Valid Codex status rejected")
        }
        expect(usage.fiveHour.remainingPercent == 99 && usage.weekly.remainingPercent == 83, "duration and bucket identify windows")
        expect(usage.fiveHour.resetAt == Date(timeIntervalSince1970: 1_800_000_000), "reset epoch retained")
        expect(credits.displayCount == 2 && credits.availableCredits.map(\.id) == ["fixture-credit"], "count is authoritative with partial detail")
        expect(credits.availableCredits[0].expiresAt == usage.fiveHour.resetAt, "credit expiry uses epoch seconds")

        let partial = CodexClient.parseStatus([
            "rateLimits": ["primary": week],
            "rateLimitResetCredits": ["availableCount": 1, "credits": NSNull()]
        ], planType: "self_serve_business_prolite")
        guard case .success(let onlyWeekly) = partial.usage, case .success(let countOnly) = partial.resets else {
            fatalError("Valid partial Codex status rejected")
        }
        expect(!onlyWeekly.fiveHourReported && onlyWeekly.weeklyReported, "absent short windows remain unreported")
        expect(countOnly.displayCount == 1 && countOnly.availableCredits.isEmpty, "only detailed credits can be spent")
        let other = CodexClient.parseStatus(["rateLimits": ["limitId": "codex_other", "primary": five]], planType: nil)
        if case .failure = other.usage {} else { fatalError("Another model's quota was presented as Codex") }
        if case .failure = other.resets {} else { fatalError("Omitted credits were presented as zero") }
    }

    static func testAppServer(in root: URL) async throws {
        let suite = "CodexResetTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Could not isolate reset preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        func account(_ email: String, active: Bool) -> CodexAccount {
            CodexAccount(selector: "", email: email, plan: "Plus", fiveHourUsage: "-", weeklyUsage: "-",
                         fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "-", isActive: active)
        }

        let initialization = #"""
        #!/bin/sh
        [ "$#" = 3 ] && [ "$1 $2 $3" = "app-server --listen stdio://" ] || exit 1
        read_request() {
          IFS= read -r request || exit 2
          case "$request" in *'"method":"'"$1"'"'*) ;; *) exit 3 ;; esac
        }
        read_request initialize
        printf '%s\n' '{"id":0,"result":{}}'
        read_request initialized
        read_request 'account/read'
        case "$request" in *'"refreshToken":false'*) ;; *) exit 4 ;; esac
        """#
        let active = account("one@example.com", active: true)
        let inactive = account("two@example.com", active: false)
        let identity = #"""
        printf '%s\n' '{"id":1,"result":{"account":{"type":"chatgpt","email":"one@example.com","planType":"plus"}}}'
        """#
        let limits = #"""
        read_request 'account/rateLimits/read'
        printf '%s\n' '{"method":"account/updated","params":{"reason":"workspaceRoutingReady"}}' '{"method":"account/rateLimits/updated","params":{}}' '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":90,"windowDurationMins":300}},"rateLimitResetCredits":{"availableCount":1,"credits":[{"id":"credit-1","resetType":"codexRateLimits","status":"available"}]}}}'
        """#
        let consume = #"""
        read_request 'account/read'
        printf '%s\n' '{"id":3,"result":{"account":{"type":"chatgpt","email":"one@example.com","planType":"plus"}}}'
        read_request 'account/rateLimitResetCredit/consume'
        case "$request" in *'"creditId":"credit-1"'*) ;; *) exit 5 ;; esac
        key="$(printf '%s' "$request" | /usr/bin/sed -n 's/.*"idempotencyKey":"\([^"]*\)".*/\1/p')"
        [ -n "$key" ] || exit 6
        if [ ! -f "$0.key" ]; then
          printf '%s' "$key" > "$0.key"
          exit 0
        fi
        [ "$key" = "$(/bin/cat "$0.key")" ] || exit 7
        printf '%s\n' '{"id":4,"result":{"outcome":"alreadyRedeemed"}}'
        """#
        func client(named name: String, script: String, timeout: TimeInterval = 2) throws -> CodexClient {
            let executable = root.appendingPathComponent(name)
            try Data((script + "\n").utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            return CodexClient(executable: executable.path, timeout: timeout, defaults: defaults)
        }

        let service = try client(named: "codex", script: [initialization, identity, limits, consume].joined(separator: "\n"))
        let loaded = await service.fetchStatus(for: [active, inactive])
        expect(loaded.usage[active.email]?.fiveHour.remainingPercent == 10 && loaded.usageError == nil,
               "workspace routing notification does not invalidate a verified account")
        expect(loaded.usage[inactive.email] == nil && loaded.resets[inactive.email]?.lastError != nil, "inactive login makes no request")
        expect(loaded.resets[active.email]?.availableCredits.map(\.id) == ["credit-1"], "matching signed-in account exposes credit")
        let listing = #"""
        {"command":"list","accounts":[
          {"email":"one@example.com","active":true,"account_key":"a"},
          {"email":"wrong@example.com","active":false,"account_key":"b"},
          {"email":"two@example.com","active":false,"account_key":"c"},
          {"email":"missing@example.com","active":false,"account_key":"d"},
          {"email":"dup@example.com","active":false,"account_key":"e"},
          {"email":"DUP@example.com","active":false,"account_key":"f"}
        ]}
        """#
        let isolated = try client(named: "saved", script: [initialization, #"""
        [ "$HOME" = "$CODEX_HOME" ] && [ "$CODEX_HOME" -ef . ] || exit 10
        /usr/bin/grep -q '"refresh_token":""' auth.json || exit 11
        /usr/bin/grep -q 'private-refresh' auth.json && exit 12
        printf '%s\n' "$CODEX_HOME" >> "$0.homes"
        printf '%s\n' '{"id":1,"result":{"account":{"type":"chatgpt","email":"TWO@example.com"}}}'
        """#, limits].joined(separator: "\n"))
        var temporaryRoot: URL?
        let savedUsage = isolated.savedUsage(listing: listing) { directory in
            temporaryRoot = directory.deletingLastPathComponent()
            let fixture = #"{"auth_mode":"chatgpt","tokens":{"id_token":"fake","access_token":"fake","refresh_token":"private-refresh"}}"#
            for name in ["YQ", "Yg", "Yw", "ZQ", "Zg"] {
                try! Data(fixture.utf8).write(to: directory.appendingPathComponent(name + ".auth.json"))
            }
            return true
        }
        expect(savedUsage.count == 1 && savedUsage[inactive.email]?.fiveHour.remainingPercent == 10,
               "manual refresh accepts only the verified login after a different account fails")
        let homes = try String(contentsOf: root.appendingPathComponent("saved.homes"), encoding: .utf8).split(separator: "\n")
        expect(homes.count == 2 && Set(homes).count == 2, "separate homes, skipping active, absent and ambiguous logins")
        expect(!FileManager.default.fileExists(atPath: temporaryRoot!.path), "private export and session directories are removed")
        let cached = CodexUsageCache(defaults: defaults)
        cached.recordVerified(savedUsage[inactive.email]!, for: inactive)
        expect(cached.snapshots(for: [active, inactive]) == savedUsage, "verified manual quota reaches inactive rows")
        let failedExport = isolated.savedUsage(listing: listing) { directory in
            temporaryRoot = directory.deletingLastPathComponent()
            return false
        }
        expect(failedExport.isEmpty && !FileManager.default.fileExists(atPath: temporaryRoot!.path), "failed export is removed")
        expect(isolated.savedUsage(listing: "table") { _ in fatalError("no export for table output") }.isEmpty,
               "legacy listings cannot trigger an unverified read")

        // An extra config folder is read as its own Codex home and keeps the real HOME.
        let folder = root.appendingPathComponent(".codex-work", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let folderClient = try client(named: "folder", script: [initialization, #"""
        [ "${CODEX_HOME##*/}" = .codex-work ] && [ "$HOME" != "$CODEX_HOME" ] || exit 10
        printf '%s\n' '{"id":1,"result":{"account":{"type":"chatgpt","email":"TWO@example.com","planType":"plus"}}}'
        """#, limits].joined(separator: "\n"))
        guard case .success(let folderReading)? = folderClient.folderUsage([folder])[folder] else { fatalError("Config folder must report its account") }
        expect(folderReading.email == "TWO@example.com" && folderReading.usage?.fiveHour.remainingPercent == 10, "config folder quota")
        expect(CodexFolderReading.unlisted([(folder, folderReading)], in: [active, inactive]).isEmpty, "a listed account is not repeated")
        let unlisted = CodexFolderReading.unlisted([(folder, folderReading), (root, folderReading)], in: [active])
        expect(unlisted.count == 1 && unlisted[0].configFolder == folder && !unlisted[0].isActive, "an unlisted folder account appears once")
        expect(unlisted[0].applying(folderReading.usage!).configFolder == folder, "applying usage keeps the folder")
        let secondFolder = root.appendingPathComponent("second/.codex-work", isDirectory: true)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        expect(folderClient.folderUsage([folder, secondFolder, root]).filter { if case .success = $0.value { return true } else { return false } }
            .keys.sorted { $0.path < $1.path } == [folder, secondFolder].sorted { $0.path < $1.path }, "each folder keeps its own result")
        let emptyFolder = try client(named: "folder-signed-out", script: [initialization,
            #"printf '%s\n' '{"id":1,"result":{"account":null}}'"#].joined(separator: "\n"))
        if case .signedOut? = emptyFolder.folderUsage([folder])[folder] {} else { fatalError("A signed-out folder must be recognised") }
        let skipped = isolated.savedUsage(listing: listing, skipping: ["two@example.com"]) { _ in true }
        expect(skipped.isEmpty, "accounts read from a folder skip the saved export")

        let ambiguous = await service.fetchStatus(for: [active, account("ONE@example.com", active: false)])
        expect(ambiguous.usage.isEmpty && ambiguous.usageError != nil, "shared email is insufficient to verify workspace")

        let wrongIdentity = try client(named: "wrong-account", script: [initialization,
            #"printf '%s\n' '{"id":1,"result":{"account":{"type":"chatgpt","email":"two@example.com"}}}'"#
        ].joined(separator: "\n"))
        let rejected = await wrongIdentity.fetchVerifiedStatus(email: active.email)
        if case .failure(let message) = rejected.usage {
            expect(message.contains("verify"), "mismatched active account rejected")
        } else { fatalError("Usage associated with wrong email") }

        let changedIdentity = try client(named: "changed-account", script: [initialization, identity,
            #"read_request 'account/rateLimits/read'"#,
            #"printf '%s\n' '{"method":"account/updated","params":{"reason":"login"}}'"#
        ].joined(separator: "\n"))
        let changed = await changedIdentity.fetchStatus(for: [active])
        expect(changed.usage.isEmpty && changed.usageError != nil, "account change notifications invalidate a reading")

        let signedOut = try client(named: "signed-out", script: [initialization,
            #"printf '%s\n' '{"id":1,"result":{"account":null}}'"#
        ].joined(separator: "\n"))
        let login = await signedOut.fetchStatus(for: [active])
        expect(login.resets[active.email]?.needsLogin == true, "signed-out CLI offers login")

        let unauthorized = try client(named: "unauthorized", script: [initialization, identity,
            #"read_request 'account/rateLimits/read'"#,
            #"printf '%s\n' '{"id":2,"error":{"code":-32603,"message":"401 Unauthorized"}}'"#
        ].joined(separator: "\n"))
        let expired = await unauthorized.fetchStatus(for: [active])
        expect(expired.resets[active.email]?.needsLogin == true, "App Server 401 offers login")

        let unresponsive = try client(named: "unresponsive", script: [initialization,
            "IFS= read -r unused"
        ].joined(separator: "\n"), timeout: 0.1)
        let timedOut = await unresponsive.fetchVerifiedStatus(email: active.email)
        if case .failure(let message) = timedOut.usage {
            expect(message.contains("timed out"), "unresponsive App Server fails within its timeout")
        } else { fatalError("An unresponsive App Server returned usage") }

        let first = await service.consumeResetCredit(email: active.email, creditID: "credit-1")
        if case .unconfirmed(let receipt) = first {
            expect(receipt.creditCountBefore == 1 && receipt.usageBefore?.fiveHour.remainingPercent == 10,
                   "a dropped reset outcome retains the baseline for verification")
        } else { fatalError("A dropped reset response was reported as definitive") }
        expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("codex.key").path), "one reset request reached the fixture")
        let persisted = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("codexResetRedemption.v1.") }
        expect(persisted.count == 1 && !persisted[0].contains(active.email) && !persisted[0].contains("credit-1"),
               "persistent reset key contains no account email or credit ID")
        let restarted = try client(named: "codex", script: [initialization, identity, limits, consume].joined(separator: "\n"))
        let second = await restarted.consumeResetCredit(email: active.email, creditID: "credit-1")
        if case .success(let receipt) = second {
            expect(receipt.creditCountBefore == 1 && receipt.usageBefore?.fiveHour.remainingPercent == 10,
                   "retry reuses the stored idempotency key after client recreation")
        } else { fatalError("Retry did not reuse the fixture's idempotency key") }
    }

    static func testConfirmation() {
        let used = DirectUsageSnapshot(fiveHour: .init(remainingPercent: 1, resetAt: nil), weekly: .init(remainingPercent: 35, resetAt: nil))
        let refilled = DirectUsageSnapshot(fiveHour: .init(remainingPercent: 100, resetAt: nil), weekly: .init(remainingPercent: 35, resetAt: nil))
        let receipt = ResetConsumeReceipt(usageBefore: used, creditCountBefore: 3)
        let confirmed = ResetConfirmation(currentCreditCount: 2, receipt: receipt, usage: refilled)
        expect(confirmed.creditConfirmed && confirmed.usageConfirmed, "both independent confirmations required")
        expect(!ResetConfirmation(currentCreditCount: 3, receipt: receipt, usage: refilled).creditConfirmed,
               "unchanged credits stay pending")
        expect(!ResetConfirmation(currentCreditCount: 2, receipt: receipt, usage: nil).usageConfirmed,
               "missing live reading stays pending")
        expect(!ResetConfirmation(currentCreditCount: 2, receipt: receipt, usage: used).usageConfirmed,
               "unchanged usage stays pending")
        var unreported = refilled
        unreported.fiveHourReported = false
        expect(!ResetConfirmation(currentCreditCount: 2, receipt: receipt, usage: unreported).usageConfirmed,
               "unreported windows never verify")
    }

    static func testBundledCodexPath(_ resources: URL) throws {
        func install(_ relativePath: String, permissions: Int = 0o755) throws -> String {
            let executable = resources.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: executable.path)
            return executable.path
        }
        func resolve() -> String? { DesktopApplication.bundledCodexPath(in: resources.path) }
        expect(resolve() == nil, "missing bundles fall back to the normal CLI lookup")
        let legacy = try install("codex")
        expect(resolve() == legacy, "legacy ChatGPT bundles still work")
        let commands = CodexCommands()
        let legacyPath = commands.augmentedPath(from: nil, desktopResources: resources.path)
        expect(legacyPath.split(separator: ":").filter { $0 == resources.path }.count == 1, "legacy resources appear once on PATH")
        let nested = try install("codex-cli/CodexCLI.app/Contents/MacOS/codex")
        expect(resolve() == nested, "the nested CLI is used when no launcher exists")
        let launcher = try install("codex-cli/bin/codex", permissions: 0o644)
        expect(resolve() == nested, "a non-executable launcher is ignored")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher)
        expect(resolve() == launcher, "the desktop CLI launcher takes priority")
        let path = commands.augmentedPath(from: nil, desktopResources: resources.path)
        expect(path.hasPrefix("\(resources.path)/codex-cli/bin:"), "PATH resolves the bundled CLI launcher first")
        try FileManager.default.removeItem(atPath: legacy)
        testComputerUseConfig(resources.path)
    }

    static func testComputerUseConfig(_ resources: String) {
        let legacy = "\(resources)/codex"
        let launcher = "\(resources)/codex-cli/bin/codex"
        let nested = "\(resources)/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        let service = "/fixture/Codex Computer Use.app"
        func update(_ config: String) -> String {
            DesktopApplication.computerUseConfig(config, servicePath: service, resources: resources)
        }
        let serviceLine = "SKY_CUA_SERVICE_PATH = \"\(service)\""
        let firstLine = "CODEX_CLI_PATH = \"\(legacy)\" # keep comment"
        expect(update(firstLine) == "\(serviceLine)\nCODEX_CLI_PATH = \"\(launcher)\" # keep comment",
               "stale path on the first line is repaired without dropping its comment")
        let header = "[mcp_servers.node_repl.env]\r\n"
        let config = "\(header)\tCODEX_CLI_PATH  = \"\(legacy)\"\r\n"
        let expected = "\(header)\t\(serviceLine)\r\n\tCODEX_CLI_PATH  = \"\(launcher)\"\r\n"
        expect(update(config) == expected, "repair preserves indentation and CRLF")
        expect(update(String(config.dropLast())) == String(expected.dropLast()), "an unterminated final line inherits CRLF")
        expect(update(expected) == expected, "repair is idempotent")
        let otherEnv = "[mcp_servers.other.env]\r\n\tCODEX_CLI_PATH = \"\(legacy)\"\r\n\tSKY_CUA_SERVICE_PATH = \"/fixture/unrelated.app\"\r\n"
        expect(update(otherEnv + config) == otherEnv + expected, "repair only changes the node_repl table")
        expect(update(config + otherEnv) == expected + otherEnv, "repair inserts the service before a later unrelated table")
        expect(update(otherEnv) == otherEnv, "root fallback stops at the first table")
        let mixedHeader = "# prior CRLF\r\n[mcp_servers.node_repl.env]\n"
        expect(update(mixedHeader + firstLine) == mixedHeader + "\(serviceLine)\nCODEX_CLI_PATH = \"\(launcher)\" # keep comment",
               "an unterminated line uses its local section's newline")
        let existing = "  SKY_CUA_SERVICE_PATH = \"/fixture/old.app\"\n  CODEX_CLI_PATH = \"\(nested)\""
        expect(update(existing) == "  \(serviceLine)\n  CODEX_CLI_PATH = \"\(nested)\"",
               "repair updates the existing service and preserves a working CLI")
        let custom = "CODEX_CLI_PATH = \"/custom/codex\""
        expect(update(custom) == custom, "repair leaves a custom CLI path alone")
    }

    static func testPresentation() {
        let account = CodexAccount(selector: "01", email: "one@example.com", plan: "Business", fiveHourUsage: "-", weeklyUsage: "-", fiveHourRemaining: nil, weeklyRemaining: nil, lastActivity: "-", isActive: true)
        let applied = account.applying(.init(fiveHour: .init(remainingPercent: 100, resetAt: nil), weekly: .init(remainingPercent: 42, resetAt: nil), planType: "self_serve_business_prolite"))
        expect(!applied.hasFiveHourLimit && applied.fiveHourRemaining == nil && applied.weeklyRemaining == 42,
               "weekly-only accounts present only weekly usage")
        expect(applied.email == account.email && applied.isActive, "usage update preserves identity")
        expect(applied.planLabel == "Business · Premium", "plan label follows App Server tier")
        expect(CodexUsageText.fiveHourReset(from: "90% (9:05)") == "09:05", "fallback clock padding preserved")
        expect(CodexUsageText.weeklyReset(from: "90% (Friday 09:00)") == "Fri 09:00", "fallback weekday parsing preserved")
        let table = CodexAuthListTable.parse("ACCOUNT EMAIL PLAN\n* 01 one@example.com Plus\n02 two@example.com Pro ignored columns\n")
        expect(table.count == 2 && table.first?.isActive == true, "legacy table keeps identity and active mark")
        expect(table.allSatisfy { $0.fiveHourRemaining == nil }, "local table never supplies stale usage")
    }

    static func testPreferences() {
        let suite = "CodexTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        expect(preferences.remindersEnabled && preferences.reminderThreshold == 10, "reminder defaults preserved")
        preferences.setCustomLabel("Demo", forEmail: "one@example.com")
        expect(preferences.accountLabels()["one@example.com"] == "Demo", "custom labels persist")
        expect(preferences.shortLabel("Demo") == "D" && preferences.shortLabel("personal") == "P", "an alias shortens to its first character")
        preferences.clearCustomLabel(forEmail: "one@example.com")
        expect(preferences.accountLabels().isEmpty, "label removal invalidates cache")
        expect(preferences.defaultLabel(forEmail: "+one@example.com") == "O", "public label is first alphanumeric character")
    }
}
