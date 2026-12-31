import Darwin
import Foundation

struct CommandResult {
    let status: Int32
    let output: String
}

enum ProcessRunner {
    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Data()

        func store(_ data: Data) {
            lock.lock()
            value = data
            lock.unlock()
        }

        func load() -> Data {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    static func run(
        _ executable: String,
        _ arguments: [String],
        environment: [String: String],
        input: Data? = nil,
        workingDirectory: URL? = nil,
        includeStandardError: Bool = true,
        timeout: TimeInterval = 15
    ) -> CommandResult {
        let process = Process()
        let outputPipe = Pipe()
        let inputPipe = input == nil ? nil : Pipe()
        let outputBox = DataBox()
        let outputGroup = DispatchGroup()
        let exited = DispatchSemaphore(value: 0)

        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = outputPipe
        process.standardError = includeStandardError ? outputPipe : FileHandle.nullDevice
        process.standardInput = inputPipe
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            return CommandResult(status: 127, output: error.localizedDescription)
        }

        outputGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outputBox.store(outputPipe.fileHandleForReading.readDataToEndOfFile())
            outputGroup.leave()
        }

        if let inputPipe, let input {
            inputPipe.fileHandleForWriting.write(input)
            inputPipe.fileHandleForWriting.closeFile()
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
        _ = outputGroup.wait(timeout: .now() + 2)
        var output = String(data: outputBox.load(), encoding: .utf8) ?? ""
        if timedOut {
            if !output.isEmpty, !output.hasSuffix("\n") {
                output += "\n"
            }
            output += "Command timed out after \(Int(timeout.rounded())) seconds."
        }
        return CommandResult(status: timedOut ? 124 : process.terminationStatus, output: output)
    }
}

extension Array {
    /// Runs blocking work side by side and keeps the input order. The limit bounds how many CLIs start at once.
    func concurrentMap<Result>(limit: Int, _ transform: (Element) -> Result) -> [Result] {
        guard count > 1, limit > 1 else { return map(transform) }
        let lock = NSLock()
        var next = 0
        var results = [Result?](repeating: nil, count: count)
        DispatchQueue.concurrentPerform(iterations: Swift.min(limit, count)) { _ in
            while true {
                lock.lock()
                let index = next
                next += 1
                lock.unlock()
                guard index < count else { return }
                let result = transform(self[index])
                lock.lock()
                results[index] = result
                lock.unlock()
            }
        }
        return results.compactMap { $0 }
    }
}

enum AgentSessionEnvironment {
    // `open` passes the caller's environment to the app. When a coding agent launches it,
    // the agent's CODEX_HOME would point the app at that agent's account.
    static func inheritedKeys(in environment: [String: String]) -> [String] {
        let markers = ["CODEX_THREAD_ID", "CODEX_CI", "T3CODE_THREAD_ID", "CLAUDECODE"]
        guard markers.contains(where: { environment[$0] != nil }) else { return [] }
        return environment.keys.filter { key in
            guard !key.hasPrefix("CODEX_ACCOUNT_SWITCHER_") else { return false }
            return ["CLAUDECODE", "CLAUDE_CONFIG_DIR"].contains(key)
                || ["CODEX_", "T3CODE_", "CLAUDE_CODE_"].contains(where: key.hasPrefix)
        }.sorted()
    }

    static func clear() {
        for key in inheritedKeys(in: ProcessInfo.processInfo.environment) { unsetenv(key) }
    }
}

enum SignInTerminal {
    // The CLI runs in an app-created .command window. Leave it open on failure
    // and target the same Terminal tab after the shell has exited on success.
    static let closeOnSuccess = #"""
        login_status=$?
        if [[ $login_status -eq 0 ]] && device=$(/usr/bin/tty); then
            /usr/bin/nohup /usr/bin/osascript - "$device" >/dev/null 2>&1 <<'APPLESCRIPT' &!
        on run argv
            set loginTTY to item 1 of argv
            tell application id "com.apple.Terminal"
                set loginWindowID to missing value
                repeat with candidate in windows
                    if (count of tabs of candidate) is 1 then
                        if tty of tab 1 of candidate is loginTTY then
                            set loginWindowID to id of candidate
                            exit repeat
                        end if
                    end if
                end repeat
                if loginWindowID is missing value then return
                repeat 25 times
                    if not (exists window id loginWindowID) then return
                    set loginWindow to window id loginWindowID
                    if (count of tabs of loginWindow) is not 1 then return
                    set loginTab to tab 1 of loginWindow
                    set currentTTY to tty of loginTab
                    if currentTTY is not loginTTY and currentTTY is not "" then return
                    if not busy of loginTab then
                        close loginWindow
                        return
                    end if
                    delay 0.2
                end repeat
            end tell
        end run
        APPLESCRIPT
        fi
        exit $login_status
        """# + "\n"
}

enum ComputerUsePluginLocator {
    static func latestApp(in versionsRoot: URL, fileManager: FileManager = .default) -> URL? {
        guard let versionDirectories = try? fileManager.contentsOfDirectory(
            at: versionsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return versionDirectories
            .compactMap { directory -> (version: String, app: URL)? in
                let app = directory.appendingPathComponent("Codex Computer Use.app", isDirectory: true)
                guard fileManager.fileExists(atPath: app.path) else { return nil }
                return (directory.lastPathComponent, app)
            }
            .sorted { left, right in
                left.version.compare(right.version, options: .numeric) == .orderedDescending
            }
            .first?.app
    }

    static func latestApp(homeDirectory: String, fileManager: FileManager = .default) -> URL? {
        latestApp(
            in: URL(fileURLWithPath: homeDirectory)
                .appendingPathComponent(".codex/plugins/cache/openai-bundled/computer-use", isDirectory: true),
            fileManager: fileManager
        )
    }
}
