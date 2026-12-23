import Foundation
import RefillCore

/// What `account/rateLimits/read` answers. Only the parts that are used.
struct RateLimits: Decodable {
    struct Window: Decodable {
        var usedPercent: Double
        var windowDurationMins: Int?
        var resetsAt: Double?
    }

    struct Bucket: Decodable {
        var primary: Window?
        var secondary: Window?

        var windows: [LimitWindow] {
            [primary, secondary].compactMap { window in
                guard let window, let resetsAt = window.resetsAt else { return nil }
                return LimitWindow(
                    minutes: window.windowDurationMins, usedPercent: window.usedPercent,
                    resetsAt: Date(timeIntervalSince1970: resetsAt)
                )
            }
        }
    }

    /// What Codex itself says about going on. It asks not to work this out from percentages.
    var ordinaryUsageAllowed: Bool?
    var rateLimits: Bucket?
    var rateLimitsByLimitId: [String: Bucket]?

    func answer(now: Date) -> QuotaAnswer {
        if ordinaryUsageAllowed == true { return .available }
        let windows = (rateLimitsByLimitId?["codex"] ?? rateLimits)?.windows ?? []
        let open = windows.filter { $0.resetsAt > now }
        let hit: LimitWindow?
        if ordinaryUsageAllowed == false {
            // It is certain that something is used up, so the fullest window will do when none reads 100 %.
            hit = open.filter(\.isFull).max { $0.resetsAt < $1.resetsAt } ?? open.max { $0.usedPercent < $1.usedPercent }
            guard hit != nil else { return .unreadable("no more usage, but no reset time either") }
        } else {
            guard !windows.isEmpty else { return .unreadable("no figures") }
            hit = open.filter(\.isFull).max { $0.resetsAt < $1.resetsAt }
        }
        guard let hit else { return .available }
        return .exhausted(
            StopFinder.window(minutes: hit.minutes, resetsIn: hit.resetsAt.timeIntervalSince(now)), resetsAt: hit.resetsAt
        )
    }
}

/// What `thread/turns/list` answers, newest first.
struct TurnList: Decodable {
    struct Turn: Decodable {
        var id: String
        var startedAt: Double?
    }

    var data: [Turn]

    /// Whether the turn that stopped is still the last one.
    func answer(from turn: String, since: Date) -> MovedOnAnswer {
        guard let last = data.first else { return .unreadable("no turns") }
        guard last.id != turn else { return .no }
        // Also when the user has gone back to an earlier point: it is no longer the conversation that stopped.
        return .yes(NewTurn(id: last.id, startedAt: last.startedAt.map(Date.init(timeIntervalSince1970:)) ?? since, starter: .unknown))
    }
}

/// What `thread/queue/list` answers.
struct QueueList: Decodable {
    struct Entry: Decodable {
        struct Part: Decodable { var text: String? }

        var id: String
        var input: [Part]

        var isOurs: Bool { input.contains { $0.text.map(ContinueMessage.isOurs) ?? false } }
    }

    var data: [Entry]
    var nextCursor: String?
}

struct QueueDeletion: Decodable { var deleted: Bool }
