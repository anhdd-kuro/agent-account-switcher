import Foundation

enum ClaudeCLI {
    private struct AuthStatus: Decodable {
        let loggedIn: Bool
        let authMethod: String?
        let email: String?
        let orgId: String?
        let orgName: String?
        let subscriptionType: String?
    }

    static func executable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = [
            home.appendingPathComponent(".local/bin/claude").path,
            home.appendingPathComponent(".claude/local/claude").path,
            home.appendingPathComponent(".volta/bin/claude").path,
            home.appendingPathComponent(".bun/bin/claude").path,
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ] + path.split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/claude" }
        let files = FileManager.default
        if let executable = candidates.first(where: files.isExecutableFile(atPath:)) { return executable }
        let versions = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        let directories = (try? files.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)) ?? []
        return directories.sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            .lazy.map { $0.appendingPathComponent("bin/claude").path }.first(where: files.isExecutableFile(atPath:))
    }

    static func authStatus(configurationDirectory: URL? = nil) -> Result<ClaudeAccountSummary?, ClaudeError> {
        guard let executable = executable() else {
            return .failure(.message("Claude Code CLI not found"))
        }
        return authStatus(using: executable, configurationDirectory: configurationDirectory)
    }

    static func usageExportCommand(for account: ClaudeUsageImport.Account, directory: String, importer: String) throws -> String {
        guard let cli = executable() else { throw ClaudeError.message("Claude Code CLI could not be found.") }
        let path = (directory as NSString).expandingTildeInPath
        guard path.hasPrefix("/"), path.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ClaudeError.message("Enter the full path to the Claude config folder.")
        }
        let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").path
        let quote = CodexCommands.shellEscaped
        let config = (path as NSString).standardizingPath == defaultDirectory ? "-u CLAUDE_CONFIG_DIR" : "CLAUDE_CONFIG_DIR=\(quote(path))"
        let native = "/usr/bin/env \(config) \(quote(cli))"
        let helper = quote(importer)
        let slot = account.rawValue
        let verify = "\(native) auth status | \(helper) --check-claude-usage-account \(slot)"
        let report = "\(native) -p --no-session-persistence --output-format stream-json --verbose --tools '' --strict-mcp-config --setting-sources user -- /usage | \(helper) --import-claude-usage \(slot)"
        return "\(verify) && \(report)"
    }

    static func authStatus(using executable: String, configurationDirectory: URL? = nil) -> Result<ClaudeAccountSummary?, ClaudeError> {
        let result = ProcessRunner.run(executable, ["auth", "status"], environment: cliEnvironment(executable: executable, configurationDirectory: configurationDirectory), timeout: 10)
        let parsed = parseAuthStatus(result)
        // Claude Code may report a generic OAuth fallback for an unsigned-in config directory.
        if configurationDirectory != nil, case .success(let account?) = parsed,
           account.id == "claude-code:oauth_token", account.plan.isEmpty {
            return .success(nil)
        }
        return parsed
    }

    private static let minimumQuotaVersion = [2, 1, 332]
    static let quotaVersionRequirement = "Claude Code \(minimumQuotaVersion.map(String.init).joined(separator: ".")) or later is required to refresh quotas."

    static func canReadQuota(using executable: String) -> Bool {
        let result = ProcessRunner.run(executable, ["--version"], environment: cliEnvironment(executable: executable), timeout: 5)
        guard result.status == 0, let version = result.output.split(whereSeparator: \.isWhitespace).first else { return false }
        let components = version.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard components.count == 3 else { return false }
        return !components.lexicographicallyPrecedes(minimumQuotaVersion)
    }

    static func readQuota(using executable: String, account: ClaudeUsageImport.Account, directory: URL,
                          expectedIdentity: String?) -> Result<ClaudeUsageReading, ClaudeError> {
        let environment = cliEnvironment(executable: executable, configurationDirectory: directory)
        func identity() -> String? {
            let result = ProcessRunner.run(executable, ["auth", "status"], environment: environment,
                                           includeStandardError: false, timeout: 10)
            guard result.status == 0, ClaudeUsageImport.account(fromAuthStatus: Data(result.output.utf8)) == account,
                  case .success(let profile?) = parseAuthStatus(result), !profile.email.isEmpty else { return nil }
            return profile.id
        }
        guard let before = identity(), expectedIdentity == nil || expectedIdentity == before else {
            return .failure(.message("Sign in to the saved profile to refresh its quota."))
        }
        guard let reading = requestUsage(using: executable, directory: directory, environment: environment) else {
            return .failure(.message("Claude Code did not return plan limits."))
        }
        guard identity() == before else {
            return .failure(.message("The Claude Code sign-in changed during refresh."))
        }
        return .success(reading)
    }

    /// Reads whichever account an extra config folder is signed in to. Nil means signed out.
    static func readFolder(using executable: String, directory: URL) -> Result<ClaudeFolderAccount?, ClaudeError> {
        func identity() -> Result<ClaudeAccountSummary?, ClaudeError> { authStatus(using: executable, configurationDirectory: directory) }
        switch identity() {
        case .failure(let error): return .failure(error)
        case .success(let account):
            guard let account, !account.email.isEmpty else { return .success(nil) }
            let usage = requestUsage(using: executable, directory: directory,
                                     environment: cliEnvironment(executable: executable, configurationDirectory: directory))
            guard case .success(let after?) = identity(), after.id == account.id else {
                return .failure(.message("The Claude Code sign-in changed during refresh."))
            }
            return .success(ClaudeFolderAccount(account: account, usage: usage))
        }
    }

    /// Asks the user's own Claude Code for plan limits over the Agent SDK control protocol. No prompt is sent.
    private static func requestUsage(using executable: String, directory: URL, environment: [String: String]) -> ClaudeUsageReading? {
        let requests = [
            #"{"type":"control_request","request_id":"1","request":{"subtype":"initialize","hooks":null}}"#,
            #"{"type":"control_request","request_id":"2","request":{"subtype":"get_usage","skip_behaviors":true}}"#
        ].joined(separator: "\n") + "\n"
        // Older versions also scan local transcripts for activity stats. Keep that scan
        // out of quota refreshes, including when profiles share a projects symlink.
        let projects = directory.appendingPathComponent("projects", isDirectory: true).resolvingSymlinksInPath()
        // The sandbox matches the filesystem path (e.g. /private/var, not /var).
        let canonicalPath = try? projects.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        let quotaProfile = #"(version 1) (allow default) (deny file-read-data (subpath (param "PROJECTS")))"#
        let result = ProcessRunner.run("/usr/bin/sandbox-exec", [
            "-D", "PROJECTS=\(canonicalPath ?? projects.path)", "-p", quotaProfile,
            executable, "-p", "--safe-mode", "--no-session-persistence", "--input-format", "stream-json",
            "--output-format", "stream-json", "--verbose", "--tools", "", "--strict-mcp-config"
        ], environment: environment, input: Data(requests.utf8), workingDirectory: FileManager.default.temporaryDirectory,
           includeStandardError: false, timeout: 20)
        guard result.status == 0 else { return nil }
        return ClaudeUsageImport.controlReading(from: Data(result.output.utf8), requestID: "2", now: Date())
    }

    static func parseAuthStatus(_ result: CommandResult) -> Result<ClaudeAccountSummary?, ClaudeError> {
        guard result.status == 0 || result.status == 1,
              let status = try? JSONDecoder().decode(AuthStatus.self, from: Data(result.output.utf8)),
              status.loggedIn == (result.status == 0) else {
            return .failure(.message("Could not read Claude Code sign-in status"))
        }
        guard status.loggedIn else { return .success(nil) }

        let email = nonempty(status.email) ?? ""
        let organization = nonempty(status.orgId) ?? ""
        let method: String
        switch status.authMethod {
        case "claude.ai", "oauth_token", "api_key", "api_key_helper", "third_party": method = status.authMethod ?? "unknown"
        default: method = "unknown"
        }
        let id = if email.isEmpty {
            "claude-code:\(method)"
        } else {
            organization.isEmpty ? email : "\(email):\(organization)"
        }
        let organizationName = nonempty(status.orgName)
        let title = if let organizationName, !organizationName.hasSuffix("'s Organization") {
            organizationName
        } else {
            email.isEmpty ? "Claude Code" : "Personal"
        }

        let plan: String
        switch status.subscriptionType?.lowercased() {
        case "free": plan = "Claude Free"
        case "pro": plan = "Claude Pro"
        case "max": plan = "Claude Max"
        case "ultra": plan = "Claude Ultra"
        case "team": plan = "Claude Team"
        case "enterprise": plan = "Claude Enterprise"
        default:
            switch method {
            case "api_key", "api_key_helper": plan = "API key"
            case "third_party": plan = "Third-party provider"
            default: plan = ""
            }
        }

        return .success(ClaudeAccountSummary(
            id: id, title: title, email: email, plan: plan
        ))
    }

    static func openLoginTerminal(email: String?, configurationDirectory: URL? = nil) throws {
        var arguments = ["auth", "login"]
        if let email, email.contains("@") { arguments += ["--email", email] }
        try openTerminal(arguments: arguments, title: "Sign in to Claude", configurationDirectory: configurationDirectory)
    }

    static func openProfileTerminal(_ account: ClaudeUsageImport.Account, configurationDirectory: URL) throws {
        try openTerminal(arguments: [], title: "Claude \(account.rawValue.capitalized)", configurationDirectory: configurationDirectory)
    }

    private static func openTerminal(arguments: [String], title: String, configurationDirectory: URL?) throws {
        guard let executable = executable() else {
            throw ClaudeError.message("Claude Code CLI not found. Install it from claude.com/claude-code.")
        }
        let environment = cliEnvironment(executable: executable, configurationDirectory: configurationDirectory)
        let script = terminalScript(executable: executable, arguments: arguments, environment: environment)
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("claude-terminal-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("\(title).command")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try script.write(to: url, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            let result = ProcessRunner.run("/usr/bin/open", ["-a", "Terminal", url.path], environment: environment, timeout: 10)
            guard result.status == 0 else { throw ClaudeError.message("Could not open Claude Code in Terminal.") }
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    static func terminalScript(executable: String, arguments: [String], environment: [String: String]) -> String {
        let quote = CodexCommands.shellEscaped
        let config = environment["CLAUDE_CONFIG_DIR"].map { "export CLAUDE_CONFIG_DIR=\(quote($0))" } ?? "unset CLAUDE_CONFIG_DIR"
        let command = ([executable] + arguments).map(quote).joined(separator: " ")
        return """
        #!/bin/zsh -f
        trap '/bin/rm -f -- "$0"; /bin/rmdir -- "${0:h}"' EXIT
        export PATH=\(quote(environment["PATH"] ?? "/usr/bin:/bin"))
        \(config)
        # Use the verified profile login even if the Terminal shell exports a provider override.
        unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_PROFILE
        unset ANTHROPIC_FEDERATION_RULE_ID ANTHROPIC_ORGANIZATION_ID
        unset CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_OAUTH_REFRESH_TOKEN CLAUDE_CODE_OAUTH_SCOPES
        unset CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY
        \(command)

        """ + SignInTerminal.closeOnSuccess
    }

    static func baseEnvironment(executable: String) -> [String: String] {
        let bin = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        return ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "PATH": "\(bin):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "USER": NSUserName()]
    }

    static func cliEnvironment(executable: String, configurationDirectory: URL? = nil) -> [String: String] {
        var environment = baseEnvironment(executable: executable)
        let native = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").path
        if let configurationDirectory {
            let path = configurationDirectory.standardizedFileURL.path
            if path != native { environment["CLAUDE_CONFIG_DIR"] = path }
        } else if let config = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !config.isEmpty {
            environment["CLAUDE_CONFIG_DIR"] = config
        }
        return environment
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}
