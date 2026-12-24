import Foundation
import RefillCore

/// A conversation that stands still because of the quota, as far as the logs can tell.
public struct LoggedStop: Equatable, Sendable {
    /// The turn of the main conversation.
    public var turn: String
    public var conversation: String
    public var stoppedAt: Date
    /// Missing when the log has no usable figures.
    public var limit: Limit?
    public var access: Access
    public var originIsKnown: Bool
    public var folder: String?

    public struct Limit: Equatable, Sendable {
        public var window: QuotaWindow
        public var resetsAt: Date
        /// False when no window was quite full, so this is the likeliest one.
        public var isCertain = true
    }
}

/// Finds the stops in what the logs say. Opens no files.
struct StopFinder {
    struct Log: Sendable {
        var head: SessionHead
        var last: TurnMark?
        var windows: [LimitWindow] = []
        var access: Access = .unreadable

        /// Not a subtask.
        var isMain: Bool { head.parent == nil && head.family == nil && !head.isHelper }

        var ownTurn: TurnMark? {
            guard let last, !last.isCopied(into: head) else { return nil }
            return last
        }
    }

    /// By conversation.
    var logs: [String: Log]

    /// Stops that are still the last thing that happened to their conversation, earliest first.
    /// A main conversation and its subtasks stopping together count once.
    func stops() -> [LoggedStop] {
        var found: [String: (stop: LoggedStop, created: Date)] = [:]
        for log in logs.values {
            guard let stop = stop(of: log) else { continue }
            guard let other = found[stop.turn] else {
                found[stop.turn] = (stop, log.head.createdAt)
                continue
            }
            if other.stop.conversation == stop.conversation {
                if stop.stoppedAt < other.stop.stoppedAt { found[stop.turn] = (stop, log.head.createdAt) }
            } else if log.head.createdAt < other.created {
                // The same turn in two conversations: the older one is the original.
                found[stop.turn] = (stop, log.head.createdAt)
            }
        }
        return found.values.map(\.stop).sorted { ($0.stoppedAt, $0.turn) < ($1.stoppedAt, $1.turn) }
    }

    private func stop(of log: Log) -> LoggedStop? {
        guard !log.head.isHelper, let turn = log.ownTurn, turn.end == .outOfQuota else { return nil }
        let stoppedAt = turn.endedAt ?? turn.writtenAt
        guard log.head.parent != nil || log.head.family != nil else {
            guard log.head.origin != .other else { return nil }
            return LoggedStop(
                turn: turn.rootID,
                conversation: log.head.id,
                stoppedAt: stoppedAt,
                limit: Self.limit(log.windows, stoppedAt: stoppedAt),
                access: log.access,
                originIsKnown: log.head.origin == .desktop,
                folder: log.head.folder
            )
        }

        guard let main = main(of: log), let mainTurn = main.ownTurn else {
            // The stop is real, but nobody knows whether the main conversation needs anything.
            return LoggedStop(
                turn: turn.rootID,
                conversation: log.head.family ?? log.head.parent ?? log.head.id,
                stoppedAt: stoppedAt,
                limit: Self.limit(log.windows, stoppedAt: stoppedAt),
                access: .unreadable,
                originIsKnown: false,
                folder: log.head.folder
            )
        }
        guard main.head.origin != .other else { return nil }
        // Older versions do not record which turn a subtask works for. Then it is the last one begun before it.
        let belongs = turn.rootID == mainTurn.id || (turn.rootID == turn.id && mainTurn.startedAt <= turn.startedAt)
        // The main conversation has to be finished, and before the subtask stopped. If it is still running
        // or ended later, it has seen what became of the subtask. If it stopped as well, it speaks for itself.
        guard belongs, mainTurn.end == .completed, mainTurn.writtenAt < turn.writtenAt else { return nil }
        return LoggedStop(
            turn: mainTurn.id,
            conversation: main.head.id,
            stoppedAt: stoppedAt,
            limit: Self.limit(log.windows.isEmpty ? main.windows : log.windows, stoppedAt: stoppedAt),
            access: main.access,
            originIsKnown: main.head.origin == .desktop,
            folder: main.head.folder
        )
    }

    private func main(of log: Log) -> Log? {
        var current = log
        var seen: Set<String> = [log.head.id]
        while let parent = current.head.parent {
            guard seen.insert(parent).inserted, let next = logs[parent] else {
                return log.head.family.flatMap { logs[$0] }
            }
            current = next
        }
        return current.head.id == log.head.id ? log.head.family.flatMap { logs[$0] } : current
    }

    /// Which limit was hit. The figures can lag behind, so a window need not read 100 %. Nil when nobody can tell.
    static func limit(_ windows: [LimitWindow], stoppedAt: Date) -> LoggedStop.Limit? {
        func limit(_ hit: LimitWindow) -> LoggedStop.Limit {
            LoggedStop.Limit(
                window: window(minutes: hit.minutes, resetsIn: hit.resetsAt.timeIntervalSince(stoppedAt)),
                resetsAt: hit.resetsAt, isCertain: hit.isFull
            )
        }
        let open = windows.filter { $0.resetsAt > stoppedAt }
        if let full = open.filter(\.isFull).max(by: { $0.resetsAt < $1.resetsAt }) { return limit(full) }
        // Figures with a window that has run out are from before it, and do not know what happened since.
        guard open.count == windows.count else { return nil }
        return open.max { $0.usedPercent < $1.usedPercent }.map(limit)
    }

    /// By length. When the length says nothing, anything more than five hours away counts as weekly.
    static func window(minutes: Int?, resetsIn seconds: TimeInterval) -> QuotaWindow {
        if let minutes, minutes >= 24 * 60 { return .weekly }
        return seconds > 5 * 3600 + 60 ? .weekly : .fiveHour
    }
}
