import Foundation

final class CodexCommands {
    private static let localOnlyProfile = "(version 1) (allow default) (deny network*)"
    private var cachedCodexAuthPath: String?
    private let codexAuthPathLock = NSLock()

    func runCodexAuth(_ args: [String]) -> CommandResult {
        guard let path = codexAuthPath() else {
            return CommandResult(status: 127, output: "codex-auth was not found in known locations.")
        }
        var arguments = args
        switch args {
        case ["list", "--skip-api", "--json"], ["list", "--skip-api"], ["clean"]:
            break
        default:
            guard args.count == 2, ["switch", "remove"].contains(args[0]),
                  args[1].contains("@"), !args[1].hasPrefix("-") else {
                return CommandResult(status: 1, output: "This codex-auth operation is unavailable in local-only mode.")
            }
            arguments.append("--json")
        }
        let result = runLocalCodexAuth(path, arguments)
        if result.status == 127 {
            invalidateCodexAuthPath()
        }
        return result
    }

    func exportLogins(to directory: URL) -> Bool {
        guard let executable = codexAuthPath() else { return false }
        return runLocalCodexAuth(executable, ["export", directory.path]).status == 0
    }

    func switchCodexAccount(_ query: String) -> CommandResult {
        runCodexAuth(["switch", query])
    }

    private func runLocalCodexAuth(_ executable: String, _ args: [String]) -> CommandResult {
        // --skip-api disables usage refresh, but account sync in codex-auth can
        // still try an API-key lookup. Keep all registry commands offline.
        ProcessRunner.run(
            "/usr/bin/sandbox-exec", ["-p", Self.localOnlyProfile, executable] + args,
            environment: appServerEnvironment(), timeout: 20
        )
    }

    func signInToCodex(deviceCode: Bool, verify: (String) async -> Bool) async -> CommandResult {
        guard let path = codexCLIPath() else {
            return CommandResult(status: 127, output: "Codex was not found. Install the official Codex CLI or desktop app.")
        }
        guard codexAuthPath() != nil else {
            return CommandResult(status: 127, output: "Install codex-auth to save Codex accounts locally.")
        }
        // The registry helper copies the outgoing login before the official CLI replaces it.
        let (before, accounts) = listCodexAccounts()
        if before.status != 0 {
            return CommandResult(status: before.status, output: "Could not prepare the local Codex account list for sign-in.")
        }

        let login = deviceCode
            ? signInToCodexInTerminal(path: path)
            : ProcessRunner.run(path, ["login"], environment: appServerEnvironment(), timeout: 180)
        guard login.status == 0 else { return login }

        let (after, updated) = listCodexAccounts()
        guard after.status == 0, let activeEmail = CodexAccount.verifiedActiveEmail(in: updated),
              accounts.allSatisfy({ account in updated.contains { $0.email == account.email } }),
              await verify(activeEmail) else {
            return CommandResult(status: 1, output: "Codex signed in, but the local account list could not verify the new login.")
        }
        return login
    }

    private func signInToCodexInTerminal(path: String) -> CommandResult {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("codex-login-\(UUID().uuidString)", isDirectory: true)
        let launchScript = directory.appendingPathComponent("Sign in to Codex.command")
        let resultFile = directory.appendingPathComponent("result")
        let environment = appServerEnvironment()
        let setup = environment["CODEX_HOME"].map { "export CODEX_HOME=\(Self.shellEscaped($0))" } ?? "unset CODEX_HOME"
        let script = """
        #!/bin/zsh -f
        export PATH=\(Self.shellEscaped(environment["PATH"] ?? "/usr/bin:/bin"))
        \(setup)
        cd -- "${0:h}" || exit 1
        trap 'printf "%s\\n" "$?" > result.tmp && /bin/mv -f result.tmp result' EXIT
        \(Self.shellEscaped(path)) login --device-auth
        """ + "\n" + SignInTerminal.closeOnSuccess
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }
            try script.write(to: launchScript, atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launchScript.path)
            let launch = ProcessRunner.run("/usr/bin/open", ["-a", "Terminal", launchScript.path], environment: environment, timeout: 10)
            guard launch.status == 0 else { return launch }

            let deadline = ProcessInfo.processInfo.systemUptime + 16 * 60
            while ProcessInfo.processInfo.systemUptime < deadline {
                if let text = try? String(contentsOf: resultFile, encoding: .utf8),
                   let status = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let message = status == 0 ? "" : "Check Terminal for the Codex sign-in result."
                    return CommandResult(status: status, output: message)
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
            return CommandResult(status: 124, output: "Codex device sign-in did not complete. Check Terminal.")
        } catch {
            return CommandResult(status: 1, output: "Could not open Terminal for Codex device sign-in.")
        }
    }

    func codexAuthPath() -> String? {
        codexAuthPathLock.lock()
        let cached = cachedCodexAuthPath
        codexAuthPathLock.unlock()
        if let cached, FileManager.default.isExecutableFile(atPath: cached) {
            return cached
        }
        let resolved = resolveCodexAuthPath()
        codexAuthPathLock.lock()
        cachedCodexAuthPath = resolved
        codexAuthPathLock.unlock()
        return resolved
    }

    func invalidateCodexAuthPath() {
        codexAuthPathLock.lock()
        cachedCodexAuthPath = nil
        codexAuthPathLock.unlock()
    }

    func resolveCodexAuthPath() -> String? {
        let home = NSHomeDirectory()
        let stableCandidates = [
            "\(home)/.local/bin/codex-auth",
            "/opt/homebrew/bin/codex-auth",
            "/usr/local/bin/codex-auth"
        ]
        if let path = stableCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
           runLocalCodexAuth(path, ["--version"]).status == 0 {
            return path
        }

        for binDirectory in nodeBinDirectories {
            let path = binDirectory.appendingPathComponent("codex-auth").path
            if FileManager.default.isExecutableFile(atPath: path),
               runLocalCodexAuth(path, ["--version"]).status == 0 {
                return path
            }
        }

        let fallback = ProcessRunner.run(
            "/usr/bin/which",
            ["codex-auth"],
            environment: appServerEnvironment(),
            timeout: 5
        )
        if fallback.status == 0 {
            let path = fallback.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty, FileManager.default.isExecutableFile(atPath: path),
               runLocalCodexAuth(path, ["--version"]).status == 0 {
                return path
            }
        }

        return nil
    }

    func run(_ executable: String, _ args: [String]) -> CommandResult {
        var environment = augmentedEnvironment()
        let bundledNode = "\(DesktopApplication.resourcesPath)/node"
        if FileManager.default.isExecutableFile(atPath: bundledNode) {
            environment["CODEX_AUTH_NODE_EXECUTABLE"] = bundledNode
        }
        if let bundledCodex = DesktopApplication.bundledCodexPath() {
            environment["CODEX_CLI_PATH"] = bundledCodex
        }
        return ProcessRunner.run(executable, args, environment: environment, timeout: commandTimeout(for: executable, arguments: args))
    }

    func commandTimeout(for executable: String, arguments: [String]) -> TimeInterval {
        let command = URL(fileURLWithPath: executable).lastPathComponent
        if command == "codex-auth" {
            return arguments.first == "login" ? 180 : 20
        }
        if command == "open" || command == "osascript" { return 15 }
        return 12
    }

    func augmentedEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = augmentedPath(from: environment["PATH"])
        return environment
    }

    func codexCLIPath() -> String? {
        if let bundled = DesktopApplication.bundledCodexPath() { return bundled }
        let path = augmentedPath(from: ProcessInfo.processInfo.environment["PATH"])
        return path.split(separator: ":").compactMap { directory -> String? in
            guard directory.hasPrefix("/") else { return nil }
            let candidate = "\(directory)/codex"
            return FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil
        }.first
    }

    func appServerEnvironment() -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        var environment = inherited.filter { key, _ in
            ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "CODEX_HOME"].contains(key) || key.hasPrefix("LC_")
        }
        environment["PATH"] = augmentedPath(from: inherited["PATH"])
        let bundledNode = "\(DesktopApplication.resourcesPath)/node"
        if FileManager.default.isExecutableFile(atPath: bundledNode) {
            environment["CODEX_AUTH_NODE_EXECUTABLE"] = bundledNode
        }
        return environment
    }

    func augmentedPath(from currentPath: String?, desktopResources: String = DesktopApplication.resourcesPath) -> String {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]

        var seen = Set<String>()
        var parts: [String] = []
        let nodeBins = nodeBinDirectories.map(\.path)
        var desktopPaths = [desktopResources]
        if let bundledCodex = DesktopApplication.bundledCodexPath(in: desktopResources) {
            desktopPaths.insert(URL(fileURLWithPath: bundledCodex).deletingLastPathComponent().path, at: 0)
        }
        for path in desktopPaths + nodeBins + candidates + (currentPath?.split(separator: ":").map(String.init) ?? []) {
            guard !path.isEmpty, !seen.contains(path) else { continue }
            seen.insert(path)
            parts.append(path)
        }
        return parts.joined(separator: ":")
    }

    static func shellEscaped(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func listCodexAccounts() -> (result: CommandResult, accounts: [CodexAccount]) {
        let json = runCodexAuth(["list", "--skip-api", "--json"])
        if json.status == 0, let entries = CodexAuthListJSON.parse(json.output) {
            let accounts = entries.map { entry in
                CodexAccount(
                    selector: entry.selector,
                    email: entry.email,
                    plan: entry.plan,
                    fiveHourUsage: "-",
                    weeklyUsage: "-",
                    fiveHourRemaining: nil,
                    weeklyRemaining: nil,
                    lastActivity: "-",
                    isActive: entry.isActive
                )
            }
            return (json, accounts)
        }
        // codex-auth without `--json`: its table still carries email, plan and the active mark.
        let table = runCodexAuth(["list", "--skip-api"])
        return (table, table.status == 0 ? CodexAuthListTable.parse(table.output) : [])
    }

    func verifyActiveAccount(expectedEmail: String) -> CommandResult {
        for attempt in 1...3 {
            let (result, parsed) = listCodexAccounts()
            if result.status == 0 {
                if CodexAccount.verifiedActiveEmail(in: parsed)?.caseInsensitiveCompare(expectedEmail) == .orderedSame {
                    return CommandResult(status: 0, output: "active account verified")
                }
            }
            if attempt < 3 { Thread.sleep(forTimeInterval: 0.6) }
        }
        return CommandResult(status: 1, output: "codex-auth did not report the requested account as active after three checks")
    }

    var cachedPath: String? {
        codexAuthPathLock.lock()
        defer { codexAuthPathLock.unlock() }
        return cachedCodexAuthPath
    }

    private var nodeBinDirectories: [URL] {
        let root = URL(fileURLWithPath: "\(NSHomeDirectory())/.nvm/versions/node")
        return ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            .map { $0.appendingPathComponent("bin") }
    }

}
