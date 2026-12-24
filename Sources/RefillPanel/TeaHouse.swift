import Foundation
import RefillCore

/// The scene on top of the panel: who is there, how they look, and what the hostess says.
/// Only decoration. Whatever it hints at, the panel also says in plain words.
public struct TeaHouse: Equatable, Sendable {
    /// How much of the wait is over, as a drink that goes up.
    public enum Glass: Equatable, Sendable {
        /// From 0, when the conversation stopped, to 1, when there is quota again.
        case filling(Double)
        /// Stays empty, because this one does not continue by itself.
        case empty
        /// Somebody has to look at it. Comes with a mark.
        case marked

        static let full = Glass.filling(1)
    }

    /// The hostess pours for both agents and stands for neither.
    public enum Host: String, CaseIterable, Sendable {
        /// Has the teapot in her hands.
        case proud
        case sip
        case think

        /// The name of the file in `Resources/Characters`.
        public var picture: String { "host-\(rawValue)" }
    }

    /// An agent at the counter.
    public struct Guest: Equatable, Identifiable, Sendable {
        public enum Mood: String, CaseIterable, Sendable {
            case happy
            /// Out of quota.
            case sleepy
            case think
        }

        public var id: Agent
        public var mood: Mood
        /// Nil as long as there is nothing to pour for.
        public var glass: Glass?

        public var picture: String { "\(id.rawValue)-\(mood.rawValue)" }
    }

    public var host: Host
    public var line: String
    public var guests: [Guest]

    init(_ situation: Situation, guests: [Guest], _ texts: Texts) {
        self.guests = guests
        host = switch situation {
        case .notSetUp, .waiting, .reminders: .proud
        case .paused, .idle, .nobody: .sip
        case .blocked, .attention, .held: .think
        }
        line = texts(situation.line)
    }
}

extension TeaHouse.Glass {
    init(_ record: Record, now: Date) {
        let (start, end) = (record.stop.stoppedAt, record.stop.resetsAt)
        self = switch record.phase {
        case .attention: .marked
        case _ where end <= max(start, now): .full
        case .remindOnly: .empty
        default: .filling(max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start)))
        }
    }
}

extension TeaHouse.Guest {
    /// - Parameter records: What is in the list, the next one to continue first.
    init(_ agent: Agent, _ records: [Record], isReady: Bool, now: Date) {
        let glasses = records.filter { $0.id.agent == agent }.map { (phase: $0.phase, glass: TeaHouse.Glass($0, now: now)) }
        id = agent
        if glasses.contains(where: { $0.glass == .marked }) {
            (mood, glass) = (.think, .marked)
        } else if let next = glasses.first(where: { $0.phase != .remindOnly }) ?? glasses.first(where: { $0.glass == .empty }) {
            (mood, glass) = (next.glass == .full ? .happy : .sleepy, next.glass)
        } else {
            (mood, glass) = isReady ? (.happy, .full) : (.think, nil)
        }
    }
}

/// What matters most right now. The sign, the face of the hostess and her words all follow from it.
enum Situation: CaseIterable, Sendable {
    case notSetUp
    case blocked
    case attention
    case paused
    /// No network, or on battery with the lid closed.
    case held
    case waiting
    case reminders
    case idle
    /// No agent that refiLLMe could do anything for.
    case nobody

    init(_ content: PanelContent, guests: [TeaHouse.Guest]) {
        self = switch content.banner?.kind {
        case .notSetUp: .notSetUp
        case .notSaved, .blocked: .blocked
        case _ where !content.attention.isEmpty: .attention
        case .paused: .paused
        case .offline, .lid: .held
        case nil where !content.waiting.isEmpty: .waiting
        case nil where !content.reminders.isEmpty: .reminders
        case nil: guests.contains { $0.glass != nil } ? .idle : .nobody
        }
    }

    func headline(_ content: PanelContent, _ texts: Texts) -> String {
        switch self {
        case .notSetUp: texts(.headlineNotSetUp)
        case .blocked: texts(.headlineBlocked)
        case .attention: texts(.headlineAttention, ["count": String(content.attention.count)])
        case .paused: texts(.headlinePaused)
        case .held, .waiting: texts(.headlineWaiting, ["count": String(content.waiting.count)])
        case .reminders, .idle, .nobody: texts(.headlineIdle)
        }
    }

    fileprivate var line: Texts.Key {
        switch self {
        case .notSetUp: .lineNotSetUp
        case .blocked: .lineBlocked
        case .attention: .lineAttention
        case .paused: .linePaused
        case .held: .lineHeld
        case .waiting: .lineWaiting
        case .reminders: .lineReminders
        case .idle: .lineIdle
        case .nobody: .lineNobody
        }
    }
}
