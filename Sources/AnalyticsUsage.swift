import Foundation

/// Token columns of one usage row (spec §0 bucket schema). For Codex parser state the same shape
/// holds raw cumulative usage (input inclusive of cached), as TokenTracker's `canonicalUsage`.
struct AnalyticsCounts: Codable, Equatable {
    var input = 0
    var cached = 0
    var cacheCreation = 0
    var output = 0
    var reasoning = 0
    var total = 0

    var isZero: Bool { input == 0 && cached == 0 && cacheCreation == 0 && output == 0 && reasoning == 0 && total == 0 }
    var fields: [Int] { [input, cached, cacheCreation, output, reasoning, total] }

    init() {}

    init(fields: [Int]) {
        guard fields.count >= 6 else { return }
        (input, cached, cacheCreation, output, reasoning, total) = (fields[0], fields[1], fields[2], fields[3], fields[4], fields[5])
    }

    mutating func add(_ other: AnalyticsCounts) {
        input = input.saturatingAdd(other.input)
        cached = cached.saturatingAdd(other.cached)
        cacheCreation = cacheCreation.saturatingAdd(other.cacheCreation)
        output = output.saturatingAdd(other.output)
        reasoning = reasoning.saturatingAdd(other.reasoning)
        total = total.saturatingAdd(other.total)
    }

    init(from decoder: Decoder) throws {
        self.init(fields: try decoder.singleValueContainer().decode([Int].self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fields)
    }
}

enum AnalyticsTier: String, Codable {
    case priority
    case ultrafast

    /// `thread_settings_applied.service_tier` (spec §1.4): "priority"/"fast" → Fast, "ultrafast".
    init?(serviceTier: String?) {
        switch serviceTier {
        case "priority", "fast": self = .priority
        case "ultrafast": self = .ultrafast
        default: return nil
        }
    }
}

extension Int {
    func saturatingAdd(_ other: Int) -> Int {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other > 0 ? .max : .min) : sum
    }
}

extension Sequence {
    func saturatingSum(_ value: (Element) -> Int) -> Int {
        reduce(0) { $0.saturatingAdd(value($1)) }
    }
}
