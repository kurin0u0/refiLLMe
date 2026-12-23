import Foundation
import RefillCore

/// A notification in words. It names the conversation and never quotes from it.
public struct NoticeText: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var body: String
    public var buttons: [RowButton]

    /// Nil when the user does not want to hear about this kind of thing.
    public init?(_ notice: Notice, settings: Settings, now: Date, texts: Texts) {
        let stop = notice.stop
        let values = [
            "limit": texts.limit(stop.window), "time": texts.time(stop.resetsAt, now: now),
            "left": texts.duration(stop.resetsAt.timeIntervalSince(now)), "hours": String(settings.maxHoursLate),
        ]
        let isWanted: Bool
        switch notice.kind {
        case .waiting:
            isWanted = settings.notifiesWaiting
            body = texts(stop.resetIsEstimate ? .noticeWaitingAbout : .noticeWaiting, values)
            buttons = [.skip]
        case .onlyReminding(let reason):
            isWanted = settings.notifiesWaiting
            body = reason == .weekly
                ? texts(.noticeReminding, values)
                : texts(.noticeRemindingReason, values.merging(["reason": texts.reason(reason, settings: settings)]) { $1 })
            buttons = [.continueAfterReset]
        case .continued:
            isWanted = settings.notifiesContinued
            body = texts(.noticeContinued, values)
            buttons = []
        case .needsAttention(let reason):
            isWanted = settings.notifiesAttention
            body = texts(.noticeAttention, ["reason": texts.reason(reason, settings: settings)])
            buttons = [.open]
        case .tooLate:
            isWanted = settings.notifiesAttention
            body = texts(.noticeTooLate, values)
            buttons = [.open]
        case .stillExhausted:
            // The answer to a click, so always.
            isWanted = true
            body = texts(.noticeStillExhausted, values)
            buttons = []
        }
        guard isWanted else { return nil }
        title = stop.title
        subtitle = texts.name(stop.id.agent)
    }
}
