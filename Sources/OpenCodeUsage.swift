import Foundation

/// Reads OpenCode Go limits through the user's running OpenCode service. OpenCode keeps its own credentials.
enum OpenCodeCLI {
    static func executable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".opencode/bin/opencode").path,
            home.appendingPathComponent(".local/bin/opencode").path,
            home.appendingPathComponent(".bun/bin/opencode").path,
            "/opt/homebrew/bin/opencode",
            "/usr/local/bin/opencode"
        ].first(where: FileManager.default.isExecutableFile(atPath:))
    }

    static func readUsage(using executable: String) -> Result<OpenCodeUsage, ClaudeError> {
        let environment = ClaudeCLI.baseEnvironment(executable: executable)
        func run(_ arguments: [String], timeout: TimeInterval) -> CommandResult {
            ProcessRunner.run(executable, arguments, environment: environment,
                              workingDirectory: FileManager.default.homeDirectoryForCurrentUser,
                              includeStandardError: false, timeout: timeout)
        }
        // `opencode api` may start a service, so only use one that is already running.
        let service = run(["service", "status"], timeout: 10)
        guard service.status == 0, service.output.contains("http://") else {
            return .failure(.message("Start OpenCode to read usage"))
        }
        let result = run(["api", "get", "/api/experimental/usage/limits"], timeout: 20)
        guard result.status == 0, let usage = OpenCodeUsage.parse(Data(result.output.utf8)) else {
            return .failure(.message("OpenCode did not return usage limits"))
        }
        return .success(usage)
    }
}

final class OpenCodeUsageController {
    private(set) var state = OpenCodeUsageState()
    private var isRefreshing = false
    var onChange: (() -> Void)?

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = OpenCodeCLI.executable().map(OpenCodeCLI.readUsage(using:))
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshing = false
                let next: OpenCodeUsageState
                switch result {
                case nil: next = OpenCodeUsageState()
                case .success(let usage): next = OpenCodeUsageState(isInstalled: true, usage: usage)
                case .failure(let error):
                    next = OpenCodeUsageState(isInstalled: true, usage: self.state.usage, error: error.localizedDescription)
                }
                guard next != self.state else { return }
                self.state = next
                self.onChange?()
            }
        }
    }
}
