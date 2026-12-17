import Foundation

/// One account row of `codex-auth list --json`. Usage is not read from it: the
/// official Codex CLI provides usage, so codex-auth runs local-only.
struct CodexAuthListEntry: Equatable {
    let selector: String
    let email: String
    let plan: String
    let isActive: Bool
    let accountKey: String?
}

enum CodexAuthListJSON {
    /// The accounts of a `list` document, or nil when the output is anything else
    /// (codex-auth's JSON error object, or the table of a version without `--json`).
    static func parse(_ output: String) -> [CodexAuthListEntry]? {
        guard let data = output.data(using: .utf8),
              let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              document["command"] as? String == "list",
              let accounts = document["accounts"] as? [[String: Any]] else {
            return nil
        }
        return accounts.compactMap { account in
            guard let email = account["email"] as? String, !email.isEmpty else { return nil }
            let number = (account["number"] as? NSNumber)?.intValue ?? 0
            let plan = account["plan"] as? String ?? ""
            return CodexAuthListEntry(
                selector: String(format: "%02d", number),
                email: email,
                plan: plan.isEmpty ? "Unknown" : plan.prefix(1).uppercased() + plan.dropFirst(),
                isActive: account["active"] as? Bool ?? false,
                accountKey: account["account_key"] as? String
            )
        }
    }
}
