import Foundation

struct ClaudeAccountSummary: Codable, Equatable {
    let id: String
    let title: String
    let email: String
    let plan: String

    var planLabel: String { plan.hasPrefix("Claude ") ? String(plan.dropFirst(7)) : plan }
}

enum ClaudeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}
