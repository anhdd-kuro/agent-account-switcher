import Foundation

struct OpenCodeUsage: Equatable {
    var rolling: UsageLimitWindowSnapshot?
    var weekly: UsageLimitWindowSnapshot?
    var monthly: UsageLimitWindowSnapshot?

    private struct Response: Decodable {
        struct Body: Decodable { let go: Plan? }
        struct Plan: Decodable {
            let rolling: Window?
            let weekly: Window?
            let monthly: Window?
        }
        struct Window: Decodable {
            let percent: Double
            let limited: Bool?
            let resetsAt: Double?

            var snapshot: UsageLimitWindowSnapshot? {
                guard percent.isFinite, percent >= 0 else { return nil }
                let remaining = limited == true ? 0 : Int((100 - min(100, percent)).rounded())
                let reset = resetsAt.flatMap { $0 > 0 && $0 < 253_402_300_800_000 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
                return UsageLimitWindowSnapshot(remainingPercent: remaining, resetAt: reset)
            }
        }
        let data: Body
    }

    /// Nil means an unreadable response. An account without OpenCode Go has no windows.
    static func parse(_ data: Data) -> Self? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let plan = response.data.go
        return Self(rolling: plan?.rolling?.snapshot, weekly: plan?.weekly?.snapshot, monthly: plan?.monthly?.snapshot)
    }

    /// Drops windows that have reset since they were read.
    func current(at now: Date = Date()) -> Self {
        func live(_ window: UsageLimitWindowSnapshot?) -> UsageLimitWindowSnapshot? {
            window.flatMap { ($0.resetAt ?? .distantFuture) > now ? $0 : nil }
        }
        return Self(rolling: live(rolling), weekly: live(weekly), monthly: live(monthly))
    }

    var isEmpty: Bool { rolling == nil && weekly == nil && monthly == nil }
}

struct OpenCodeUsageState: Equatable {
    var isInstalled = false
    var usage: OpenCodeUsage?
    var error: String?
}
