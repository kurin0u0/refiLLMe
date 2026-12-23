import Foundation
import RefillCore

/// A notification in words. It names the conversation and never quotes from it.
public struct NoticeText: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var body: String
    public var button: RowButton?

    public init(_ notice: Notice, settings: Settings, now: Date, texts: Texts) {
        let stop = notice.stop
        let values = [
            "limit": texts.limit(stop.window), "time": texts.time(stop.resetsAt, now: now),
            "left": texts.duration(stop.resetsAt.timeIntervalSince(now)), "hours": String(settings.maxHoursLate),
        ]
        title = stop.title
        subtitle = texts.name(stop.id.agent)
        switch notice.kind {
        case .waiting:
            body = texts(stop.resetIsEstimate ? .noticeWaitingAbout : .noticeWaiting, values)
            button = .skip
        case .onlyReminding(let reason):
            body = reason == .weekly
                ? texts(.noticeReminding, values)
                : texts(.noticeRemindingReason, values.merging(["reason": texts.reason(reason, settings: settings)]) { $1 })
            button = .continueAfterReset
        case .continued:
            body = texts(.noticeContinued, values)
        case .needsAttention(let reason):
            body = texts(.noticeAttention, ["reason": texts.reason(reason, settings: settings)])
            button = .open
        case .tooLate:
            body = texts(.noticeTooLate, values)
            button = .open
        case .stillExhausted:
            body = texts(.noticeStillExhausted, values)
        }
    }

    /// Nothing can be sent to this agent any more until the user does something about it.
    public init(_ block: Surroundings.Block, _ agent: Agent, texts: Texts) {
        title = texts.name(agent)
        subtitle = ""
        body = texts.explanation(block, agent)
    }
}
