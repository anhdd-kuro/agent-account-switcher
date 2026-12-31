import Darwin
import Foundation

/// Reads Antigravity model quotas through the official `agy usage --json` CLI.
/// Additional profiles run with a temporary `HOME` whose `.gemini` links to the config folder.
enum AntigravityCLI {
    enum ReadError: LocalizedError, Equatable {
        case authRequired(String)
        case transient(String)

        var errorDescription: String? {
            switch self {
            case .authRequired(let message), .transient(let message): return message
            }
        }

        var clearsCachedUsage: Bool {
            if case .authRequired = self { return true }
            return false
        }
    }

    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Data()
        func store(_ data: Data) { lock.lock(); value = data; lock.unlock() }
        func load() -> Data { lock.lock(); defer { lock.unlock() }; return value }
    }

    static func executable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var candidates = [
            home.appendingPathComponent(".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy"
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            candidates += pathEnv.split(separator: ":").map {
                URL(fileURLWithPath: String($0), isDirectory: true).appendingPathComponent("agy").path
            }
        }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    static func defaultGeminiDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini", isDirectory: true).standardizedFileURL
    }

    static func readUsage(using executable: String, configFolder: URL? = nil, timeout: TimeInterval = 20) -> Result<AntigravityUsage, ReadError> {
        var environment = ClaudeCLI.baseEnvironment(executable: executable)
        let workingDirectory = FileManager.default.homeDirectoryForCurrentUser
        var tempHome: URL?
        defer {
            if let tempHome { try? FileManager.default.removeItem(at: tempHome) }
        }
        if let configFolder {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("ai-account-switcher-agy-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                tempHome = root
                try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(".gemini"),
                                                           withDestinationURL: configFolder.standardizedFileURL)
                environment["HOME"] = root.path
            } catch {
                return .failure(.transient("Could not open Antigravity profile folder"))
            }
        }
        let result = runCaptured(executable, ["usage", "--json"], environment: environment,
                                 workingDirectory: workingDirectory, timeout: timeout)
        guard result.status == 0 else {
            return .failure(classifyError(stdout: result.stdout, stderr: result.stderr,
                                          fallback: "Antigravity did not return usage"))
        }
        guard let usage = AntigravityUsage.parse(Data(result.stdout.utf8)) else {
            return .failure(classifyError(stdout: result.stdout, stderr: result.stderr,
                                          fallback: "Antigravity returned unreadable usage"))
        }
        return .success(usage)
    }

    static func readAll(using executable: String, folders: [URL]) -> [(account: AntigravityAccount, result: Result<AntigravityUsage, ReadError>)] {
        let targets: [(id: String, title: String, folder: URL?)] = [
            (AntigravityAccount.defaultID, "Antigravity", nil)
        ] + folders.map { folder in
            (ConfigFolders.identity(folder), AntigravityAccount.defaultLabel(for: folder), folder)
        }
        return targets.concurrentMap(limit: RefreshPolicy.quotaLimit) { target in
            let result = readUsage(using: executable, configFolder: target.folder)
            let path = target.folder.map { ($0.path as NSString).abbreviatingWithTildeInPath }
            let account = AntigravityAccount(id: target.id, title: target.title, folderPath: path, usage: nil, error: nil)
            return (account, result)
        }
    }

    private static func runCaptured(_ executable: String, _ arguments: [String],
                                    environment: [String: String], workingDirectory: URL,
                                    timeout: TimeInterval) -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()
        let exited = DispatchSemaphore(value: 0)

        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            return (127, "", error.localizedDescription)
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.store(outPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.store(errPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }

        let timedOut = exited.wait(timeout: .now() + max(0.1, timeout)) == .timedOut
        if timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 0.5) == .timedOut {
                Darwin.kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 1)
            }
        }
        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 2)
        let stdout = String(data: outBox.load(), encoding: .utf8) ?? ""
        let stderr = String(data: errBox.load(), encoding: .utf8) ?? ""
        return (timedOut ? 124 : process.terminationStatus, stdout, timedOut ? "Command timed out" : stderr)
    }

    private static func classifyError(stdout: String, stderr: String, fallback: String) -> ReadError {
        let combined = stripControlSequences(stderr + "\n" + stdout).lowercased()
        if combined.contains("please sign in") || combined.contains("not signed in") {
            return .authRequired("Sign in with agy to read usage")
        }
        if combined.contains("api key") {
            return .authRequired("Quota unavailable for API key sessions")
        }
        if combined.contains("timed out") {
            return .transient("Antigravity timed out")
        }
        return .transient(fallback)
    }

    private static func stripControlSequences(_ text: String) -> String {
        let ansiStripped = text.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[A-Za-z]"#, with: "", options: .regularExpression)
        return String(ansiStripped.unicodeScalars.filter { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) })
    }
}

final class AntigravityUsageController {
    private(set) var state = AntigravityUsageState()
    private var isRefreshing = false
    private var pendingFolders: [URL]?
    var onChange: (() -> Void)?

    func refresh(folders: [URL]) {
        guard !isRefreshing else {
            pendingFolders = folders
            return
        }
        isRefreshing = true
        let previousByID = Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.id, $0) })
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let executable = AntigravityCLI.executable() else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.finishRefresh(next: AntigravityUsageState())
                }
                return
            }
            let results = AntigravityCLI.readAll(using: executable, folders: folders)
            let accounts = results.map { item -> AntigravityAccount in
                var account = item.account
                switch item.result {
                case .success(let usage):
                    account.usage = usage
                    account.error = nil
                case .failure(let error):
                    account.usage = error.clearsCachedUsage ? nil : previousByID[account.id]?.usage
                    account.error = error.localizedDescription
                }
                return account
            }
            let next = AntigravityUsageState(isInstalled: true, accounts: accounts, error: nil)
            DispatchQueue.main.async {
                guard let self else { return }
                self.finishRefresh(next: next)
            }
        }
    }

    private func finishRefresh(next: AntigravityUsageState) {
        isRefreshing = false
        if next != state {
            state = next
            onChange?()
        }
        if let queued = pendingFolders {
            pendingFolders = nil
            refresh(folders: queued)
        }
    }
}
