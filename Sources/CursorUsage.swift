import Foundation

// Approach and endpoint follow TokenTracker (MIT): cursor.com/api/usage-summary with the WorkOS session cookie.

enum CursorUsageError: LocalizedError {
    case notSignedIn
    case sessionExpired
    case http(Int)
    case malformed

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Sign in to Cursor CLI with agent login"
        case .sessionExpired: return "Cursor session expired. Run agent login again"
        case .http(let code): return "Cursor API returned \(code)"
        case .malformed: return "Unexpected Cursor response"
        }
    }
}

enum CursorUsageClient {
    static let appDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cursor", isDirectory: true)
    static var stateDatabase: URL { appDirectory.appendingPathComponent("User/globalStorage/state.vscdb") }
    static var cliConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/cli-config.json")
    }

    static var isInstalled: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: appDirectory.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Keychain item the Cursor CLI writes its session JWT to.
    static let keychainService = "cursor-access-token"

    /// Newer IDE builds store an opaque `cursor-…` token there, which cursor.com rejects.
    static func accessToken() -> String? {
        [keychainToken(), databaseToken()].compactMap { $0 }.first(where: { isUsableJWT($0) })
    }

    static func keychainToken() -> String? {
        let result = ProcessRunner.run("/usr/bin/security", ["find-generic-password", "-s", keychainService, "-w"], environment: [:], timeout: 5)
        guard result.status == 0 else { return nil }
        let token = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    static func isUsableJWT(_ token: String, now: Date = Date()) -> Bool {
        guard let claims = JWTClaims.decode(token) else { return false }
        guard let expiry = (claims["exp"] as? NSNumber)?.doubleValue else { return true }
        return expiry > now.timeIntervalSince1970 + 60
    }

    static func databaseToken() -> String? {
        guard FileManager.default.fileExists(atPath: stateDatabase.path) else { return nil }
        let result = ProcessRunner.run(
            "/usr/bin/sqlite3",
            ["-readonly", stateDatabase.path, "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken';"],
            environment: [:],
            timeout: 5
        )
        guard result.status == 0 else { return nil }
        let token = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count >= 10 else { return nil }
        return token
    }

    private static let oauthSubject = try! NSRegularExpression(pattern: #"^(google-oauth2|github|oidc|auth0)\|[^|]+$"#)
    private static let nativeSubject = try! NSRegularExpression(pattern: #"\|(user_[A-Za-z0-9_]+)$"#)

    /// `auth0|user_X` → `user_X`; WorkOS OAuth subjects stay as `provider|id`.
    static func normalizedSubject(_ subject: String) -> String? {
        let range = NSRange(subject.startIndex..., in: subject)
        if let match = nativeSubject.firstMatch(in: subject, range: range), let id = Range(match.range(at: 1), in: subject) {
            return String(subject[id])
        }
        return oauthSubject.firstMatch(in: subject, range: range) != nil ? subject : nil
    }

    /// The token's own subject, so the cookie never pairs one user's id with another's token.
    static func userID(jwt: String) -> String? {
        if let subject = JWTClaims.decode(jwt)?["sub"] as? String, let normalized = normalizedSubject(subject) {
            return normalized
        }
        guard let data = try? Data(contentsOf: cliConfig),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auth = object["authInfo"] as? [String: Any],
              let id = auth["authId"] as? String else { return nil }
        return normalizedSubject(id)
    }

    static func sessionCookie() -> String? {
        guard let jwt = accessToken(), let userID = userID(jwt: jwt) else { return nil }
        return "WorkosCursorSessionToken=\(userID)%3A%3A\(jwt)"
    }

    static func clampPercent(_ value: Any?) -> Int? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else { return nil }
        return Int(min(100, max(0, number)).rounded())
    }

    private static func centsPercent(_ used: Any?, _ limit: Any?) -> Int? {
        guard let used = (used as? NSNumber)?.doubleValue, let limit = (limit as? NSNumber)?.doubleValue,
              used.isFinite, limit.isFinite, limit > 0 else { return nil }
        return clampPercent(NSNumber(value: used / limit * 100))
    }

    /// Port of TokenTracker `normalizeCursorUsageSummary`.
    static func parse(_ body: [String: Any]) -> CursorUsageSnapshot {
        let individual = body["individualUsage"] as? [String: Any]
        let plan = individual?["plan"] as? [String: Any]
        let individualOnDemand = individual?["onDemand"] as? [String: Any]
        let teamOnDemand = (body["teamUsage"] as? [String: Any])?["onDemand"] as? [String: Any]
        let auto = clampPercent(plan?["autoPercentUsed"])
        let api = clampPercent(plan?["apiPercentUsed"])
        let fromIndividual = centsPercent(individualOnDemand?["used"], individualOnDemand?["limit"])
        let fromTeam = centsPercent(teamOnDemand?["used"], teamOnDemand?["limit"])

        var total = clampPercent(plan?["totalPercentUsed"])
        if total == nil {
            if let auto, let api { total = Int((Double(auto + api) / 2).rounded()) }
            else { total = api ?? auto ?? centsPercent(plan?["used"], plan?["limit"]) }
        }
        total = total ?? fromIndividual ?? fromTeam
        if total == 0 { total = fromIndividual.flatMap { $0 > 0 ? $0 : nil } ?? fromTeam.flatMap { $0 > 0 ? $0 : nil } ?? total }
        let membership = body["membershipType"] as? String
        if body["limitType"] as? String == "team" || membership == "enterprise" || membership == "team",
           let fromTeam, total == nil || total == 0 {
            total = fromTeam
        }
        let resetAt = (body["billingCycleEnd"] as? String).flatMap { ISO8601Timestamp.parse($0) }
        return CursorUsageSnapshot(membership: membership, planUsed: total, autoUsed: auto, apiUsed: api, resetAt: resetAt)
    }

    /// Refuses redirects off cursor.com so the session cookie never leaves it.
    private final class Guard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let host = request.url?.host ?? ""
            completionHandler(request.url?.scheme == "https" && (host == "cursor.com" || host == "www.cursor.com") ? request : nil)
        }
    }

    static func get(_ urlString: String, accept: String, timeout: TimeInterval = 30) throws -> Data {
        guard let cookie = sessionCookie() else { throw CursorUsageError.notSignedIn }
        var request = URLRequest(url: URL(string: urlString)!, timeoutInterval: timeout)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("https://www.cursor.com/settings", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: Guard(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(CursorUsageError.malformed)
        session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error { result = .failure(error); return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 403 { result = .failure(CursorUsageError.sessionExpired); return }
            guard (200..<300).contains(status), let data else { result = .failure(CursorUsageError.http(status)); return }
            result = .success(data)
        }.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            session.invalidateAndCancel()
            throw CursorUsageError.http(0)
        }
        return try result.get()
    }

    static func fetch() throws -> CursorUsageSnapshot {
        let data = try get("https://cursor.com/api/usage-summary", accept: "application/json")
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CursorUsageError.malformed }
        return parse(object)
    }

    /// The account's token usage events, `export-usage-events-csv?strategy=tokens` (TokenTracker's source for Cursor analytics).
    static func fetchUsageCSV() throws -> String {
        let data = try get("https://cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens", accept: "*/*", timeout: 60)
        guard let text = String(data: data, encoding: .utf8) else { throw CursorUsageError.malformed }
        return text
    }
}

final class CursorUsageController {
    private(set) var state = CursorUsageState()
    var onChange: (() -> Void)?
    private var isRefreshing = false
    private let queue = DispatchQueue(label: "cursor-usage", qos: .utility)

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        queue.async { [weak self] in
            let installed = CursorUsageClient.isInstalled
            var next = CursorUsageState(isInstalled: installed)
            if installed {
                do {
                    next.snapshot = try CursorUsageClient.fetch()
                    next.updatedAt = Date()
                } catch {
                    next.error = error.localizedDescription
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshing = false
                var merged = next
                if merged.error != nil {
                    merged.snapshot = self.state.snapshot
                    merged.updatedAt = self.state.updatedAt
                }
                if merged != self.state {
                    self.state = merged
                    self.onChange?()
                }
            }
        }
    }
}
