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

    /// None of what we look for. A plan without limits has empty buckets instead.
    var isStrange: Bool { ordinaryUsageAllowed == nil && rateLimits == nil && rateLimitsByLimitId == nil }

    func answer(now: Date) -> QuotaAnswer {
        if ordinaryUsageAllowed == true { return .available }
        let windows = (rateLimitsByLimitId?["codex"] ?? rateLimits)?.windows ?? []
        let full = windows.filter(\.isFull)
        let hit: LimitWindow?
        if ordinaryUsageAllowed == false {
            // Something is used up for certain. The time of a full window may have come without the server having
            // noticed yet: then it is still this one. When none reads 100 %, the fullest will do.
            hit = full.max { $0.resetsAt < $1.resetsAt } ?? windows.max { $0.usedPercent < $1.usedPercent }
            guard hit != nil else { return .unreadable("no more usage, but no reset time either") }
        } else {
            guard !windows.isEmpty else { return .unreadable("no figures") }
            hit = full.filter { $0.resetsAt > now }.max { $0.resetsAt < $1.resetsAt }
        }
        guard let hit else { return .available }
        return .exhausted(
            StopFinder.window(minutes: hit.minutes, resetsIn: hit.resetsAt.timeIntervalSince(now)), resetsAt: hit.resetsAt
        )
    }
}

/// What `thread/turns/list` answers, newest first.
struct TurnList: Decodable {
    struct Question: Encodable {
        var threadId: String
        var limit = 1
        var sortDirection = "desc"
        var itemsView = "notLoaded"
    }

    struct Turn: Decodable {
        var id: String
        var startedAt: Double?
        var status: String?

        /// Stopped by the user, or still going. Out of quota would be `failed`. When only a subtask ran out,
        /// the turn itself is `completed`.
        var needsNothing: Bool { status == "interrupted" || status == "inProgress" }
    }

    var data: [Turn]

    var last: LastTurn {
        guard let turn = data.first else { return .none }
        return switch turn.status {
        case "inProgress": .turn(id: turn.id, .running)
        case "completed": .turn(id: turn.id, .completed)
        case "failed": .turn(id: turn.id, .failed)
        case "interrupted": .turn(id: turn.id, .stopped)
        default: .unreadable("unknown status")
        }
    }

    /// Whether the turn that stopped is still the last one, and still stopped.
    func answer(from turn: String, since: Date) -> MovedOnAnswer {
        guard let last = data.first else { return .unreadable("no turns") }
        guard last.id != turn || last.needsNothing else { return .no }
        // Also when the user has gone back to an earlier point: it is no longer the conversation that stopped.
        return .yes(NewTurn(id: last.id, startedAt: last.startedAt.map(Date.init(timeIntervalSince1970:)) ?? since, starter: .unknown))
    }
}

/// What `thread/queue/list` answers.
struct QueueList: Decodable {
    struct Question: Encodable {
        var threadId: String
        var cursor: String?
    }

    struct Entry: Decodable {
        struct Part: Decodable { var text: String? }

        var id: String
        var input: [Part]

        var isOurs: Bool { input.contains { $0.text.map(ContinueMessage.isOurs) ?? false } }
    }

    var data: [Entry]
    var nextCursor: String?
}

struct QueueDeletion: Decodable {
    struct Question: Encodable {
        var threadId: String
        var queuedSubmissionId: String
    }

    var deleted: Bool
}
