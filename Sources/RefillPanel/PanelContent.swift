import Foundation
import RefillCore
import RefillRuntime

/// What the icon and the panel show, worked out from the list. No AppKit in here, so Linux can test it.
public struct PanelContent: Equatable, Sendable {
    public enum Icon: Equatable, Sendable {
        /// A full cup: nothing waits.
        case idle
        /// An empty one: something waits for its refill.
        case waiting
        case attention
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public var id: StopID
        public var conversation: String
        public var title: String
        /// `Codex, 5-hour limit`
        public var detail: String
        public var isFullAccess = false
        /// `continues 16:40`
        public var status: String
        /// There is a time to look forward to.
        public var isStatusProminent = false
        /// `1 h 12 min left`
        public var note: String?
        public var explanation: String?
        public var buttons: [RowButton] = []
        public var canDismiss = false
    }

    public enum Banner: Equatable, Sendable {
        case notSaved
        case paused
        case offline
        case lid
    }

    public var icon: Icon
    /// The icon in words.
    public var summary: String
    public var isPaused: Bool
    public var banner: Banner?
    public var attention: [Row] = []
    public var waiting: [Row] = []
    public var reminders: [Row] = []
    public var recent: [Row] = []

    public var isEmpty: Bool { attention.isEmpty && waiting.isEmpty && reminders.isEmpty && recent.isEmpty }

    public init(_ snapshot: Runner.Snapshot, now: Date, texts: Texts) {
        isPaused = snapshot.state.isPaused
        let active = snapshot.state.records.filter(\.isPending)
        for record in active.sorted(by: { ($0.due ?? $0.stop.resetsAt, $0.id.turn) < ($1.due ?? $1.stop.resetsAt, $1.id.turn) }) {
            var row = Row(
                id: record.id, conversation: record.stop.conversation, title: record.stop.title,
                detail: texts(.agentAndLimit, ["agent": texts.name(record.id.agent), "limit": texts.limit(record.stop.window)]),
                isFullAccess: record.stop.access == .full, status: ""
            )
            switch record.phase {
            case .attention:
                row.explanation = record.reason.map { texts.reason($0, settings: snapshot.settings) }
                row.buttons = Self.buttonsForAttention(record.reason)
                row.canDismiss = true
                attention.append(row)
            case .remindOnly:
                row.describeReminder(record, snapshot, now, texts)
                reminders.append(row)
            default:
                row.describeWaiting(record, hold: snapshot.holds[record.id.agent], now, texts)
                waiting.append(row)
            }
        }
        recent = snapshot.state.recent().map { record in
            let time = texts.time(record.since, now: now)
            return Row(
                id: record.id, conversation: record.stop.conversation, title: record.stop.title, detail: "",
                status: texts(Self.outcome(record), ["time": time])
            )
        }

        let holds = Set(snapshot.holds.filter { agent, _ in active.contains { $0.id.agent == agent && $0.phase == .waiting } }.values.map(\.kind))
        if !snapshot.isSaved {
            banner = .notSaved
        } else if isPaused {
            banner = .paused
        } else if holds.contains(.offline) {
            banner = .offline
        } else if holds.contains(.lidClosed) {
            banner = .lid
        }

        if !attention.isEmpty || !snapshot.isSaved {
            icon = .attention
            summary = texts(.iconAttention)
        } else if !waiting.isEmpty {
            icon = .waiting
            summary = texts(.iconWaiting, ["count": String(waiting.count)])
        } else {
            icon = .idle
            summary = texts(.iconIdle)
        }
    }

    private static func buttonsForAttention(_ reason: Reason?) -> [RowButton] {
        switch reason {
        case .queuedNotStarted, .mayStillRun: [.open]
        case .unclear: [.open, .continueNow]
        default: [.continueNow]
        }
    }

    private static func outcome(_ record: Record) -> Texts.Key {
        switch record.outcome {
        case .continued: record.reason == .tooLateToStop ? .continuedTooLate : .continued
        case .continuedByUser: .continuedByUser
        case .tooLate: .tooLate
        case .reminded: .reminded
        case .skipped, nil: .skipped
        }
    }
}

/// Something to press next to a conversation, or in its notification.
public enum RowButton: String, CaseIterable, Hashable, Sendable {
    case open
    case skip
    case continueNow
    case continueAfterReset

    public func title(_ texts: Texts) -> String {
        switch self {
        case .open: texts(.openConversation)
        case .skip: texts(.skip)
        case .continueNow: texts(.continueNow)
        case .continueAfterReset: texts(.continueAfterReset)
        }
    }

    /// What happens then, for those who are not sure.
    public func hint(_ texts: Texts) -> String? {
        switch self {
        case .skip: texts(.skipHint)
        case .continueNow: texts(.continueNowHint)
        case .open: texts(.openHint)
        case .continueAfterReset: nil
        }
    }

    /// Nil for opening, which is nothing the list has to know about.
    public func event(for id: StopID) -> Event? {
        switch self {
        case .open: nil
        case .skip: .skip(id)
        case .continueNow: .continueNow(id)
        case .continueAfterReset: .continueAfterReset(id)
        }
    }
}

private extension PanelContent.Row {
    mutating func describeWaiting(_ record: Record, hold: Hold?, _ now: Date, _ texts: Texts) {
        switch record.phase {
        case .waiting:
            buttons = [.skip, .continueNow]
            guard let due = record.due, due > now else {
                status = hold.map { texts($0.key) } ?? texts(.nextInLine)
                return
            }
            // The extra minute after the reset is nobody's business. A later time is, because something went wrong before.
            let isRetry = record.attempts > 0 || record.failedAsks > 0
            let time = texts.time(isRetry || due > record.stop.resetsAt + 120 ? due : record.stop.resetsAt, now: now)
            let isAbout = record.stop.resetIsEstimate && !isRetry
            status = texts(isAbout ? .continuesAbout : .continues, ["time": time])
            isStatusProminent = true
            let left = texts.duration(due.timeIntervalSince(now))
            note = if hold == .paused {
                texts(.heldPaused)
            } else if record.failedAsks > 0 {
                texts(.retryAsking, ["left": left])
            } else if record.attempts > 0 {
                texts(.retrySending, ["left": left])
            } else if isAbout {
                texts(.estimate)
            } else {
                texts(.left, ["left": left])
            }
        case .askingQuota, .checking:
            status = texts(.asking)
            buttons = [.skip]
        case .queued:
            status = texts(.queued)
            buttons = [.skip]
        case .withdrawing:
            status = texts(.withdrawing)
        default:
            status = texts(.sending)
            buttons = [.skip]
        }
    }

    mutating func describeReminder(_ record: Record, _ snapshot: Runner.Snapshot, _ now: Date, _ texts: Texts) {
        let isBack = record.stop.resetsAt <= now
        status = if isBack {
            texts(.hasReset)
        } else {
            texts(record.stop.resetIsEstimate ? .resetsAbout : .resets, ["time": texts.time(record.stop.resetsAt, now: now)])
        }
        // The line above already says that it is the weekly limit, and the label says that it has full access.
        if let reason = record.reason, reason != .weekly, reason != .fullAccess {
            explanation = texts.reason(reason, settings: snapshot.settings)
        }
        buttons = [isBack ? .continueNow : .continueAfterReset]
        canDismiss = true
    }
}

private extension Hold {
    enum Kind { case paused, blocked, offline, lidClosed }

    var kind: Kind {
        switch self {
        case .paused: .paused
        case .blocked: .blocked
        case .offline: .offline
        case .lidClosed: .lidClosed
        }
    }

    var key: Texts.Key {
        switch self {
        case .paused: .heldPaused
        case .blocked: .heldBlocked
        case .offline: .heldOffline
        case .lidClosed: .heldLid
        }
    }
}

extension Texts {
    /// Names of products stay as they are in every language.
    public func name(_ agent: Agent) -> String {
        switch agent {
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    func limit(_ window: QuotaWindow) -> String { self(window == .weekly ? .weekly : .fiveHour) }

    func reason(_ reason: Reason, settings: Settings) -> String {
        switch reason {
        case .stoppedBeforeSetup: self(.stoppedBeforeSetup)
        case .unknownOrigin: self(.unknownOrigin)
        case .weekly: self(.weeklyReason)
        case .accessUnreadable: self(.accessUnreadable)
        case .fullAccess: self(.fullAccess)
        case .tooManyInARow: self(.tooManyInARow, ["count": String(settings.maxInARow)])
        case .turnedAway: self(.turnedAway, ["count": String(Count.maxTurnedAway)])
        case .quotaUnreadable: self(.quotaUnreadable)
        case .conversationUnreadable: self(.conversationUnreadable)
        case .sendFailed: self(.sendFailed, ["count": String(Count.maxAttempts)])
        case .unclear: self(.unclear)
        case .queuedNotStarted: self(.queuedNotStarted)
        case .mayStillRun: self(.mayStillRun)
        case .tooLateToStop: self(.continuedTooLate)
        }
    }
}
