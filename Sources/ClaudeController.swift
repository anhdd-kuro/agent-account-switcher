import Foundation

final class ClaudeController {
    private(set) var accounts: [ClaudeAccountSummary] = []
    private(set) var lastError: String?
    private(set) var lastUpdatedAt: Date?
    private(set) var isRefreshing = false
    private var lastRefreshStartedAt: Date?
    private var pendingRefresh = false
    private var configurationRevision = 0
    private(set) var configurationDirectory: URL?
    private let refreshInterval: TimeInterval = 90
    private let readAuthStatus: (URL?) -> Result<ClaudeAccountSummary?, ClaudeError>
    var onChange: (() -> Void)?
    var isEnabled = true

    init(configurationDirectory: URL? = nil,
         readAuthStatus: @escaping (URL?) -> Result<ClaudeAccountSummary?, ClaudeError> = ClaudeCLI.authStatus(configurationDirectory:)) {
        self.configurationDirectory = configurationDirectory
        self.readAuthStatus = readAuthStatus
    }

    var active: ClaudeAccountSummary? { accounts.first }

    func selectConfiguration(_ directory: URL, verified account: ClaudeAccountSummary) {
        configurationDirectory = directory
        configurationRevision += 1
        pendingRefresh = false
        lastRefreshStartedAt = Date()
        apply(.success(account))
    }

    var updatedText: String {
        if isRefreshing && lastUpdatedAt == nil { return "refreshing..." }
        guard let lastUpdatedAt else { return "never" }
        let seconds = max(0, Int(Date().timeIntervalSince(lastUpdatedAt)))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        return "\(seconds / 3600)h ago"
    }

    func refreshIfNeeded(maximumAge: TimeInterval? = nil) {
        if let lastRefreshStartedAt, Date().timeIntervalSince(lastRefreshStartedAt) < (maximumAge ?? refreshInterval) { return }
        refresh()
    }

    func refresh() {
        guard isEnabled else { return }
        guard !isRefreshing else {
            pendingRefresh = true
            return
        }

        isRefreshing = true
        lastRefreshStartedAt = Date()
        let directory = configurationDirectory
        let revision = configurationRevision
        Task.detached(priority: .utility) {
            let result = self.readAuthStatus(directory)
            await MainActor.run {
                guard revision == self.configurationRevision else { return }
                self.apply(result)
            }
        }
    }

    private func apply(_ result: Result<ClaudeAccountSummary?, ClaudeError>) {
        switch result {
        case .success(let account):
            accounts = account.map { [$0] } ?? []
            lastError = nil
            lastUpdatedAt = Date()
        case .failure(let error):
            accounts = []
            lastError = error.localizedDescription
        }
        isRefreshing = false
        let shouldRefresh = pendingRefresh
        pendingRefresh = false
        onChange?()
        if shouldRefresh { refreshIfNeeded(maximumAge: 0) }
    }

    func signIn(email: String?, completion: @escaping (String?) -> Void) {
        guard isEnabled else {
            completion("Claude sign-in is disabled in demo mode.")
            return
        }
        let directory = configurationDirectory
        Task.detached(priority: .userInitiated) {
            let failure: String?
            do {
                try ClaudeCLI.openLoginTerminal(email: email, configurationDirectory: directory)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            await MainActor.run { completion(failure) }
        }
    }
}
