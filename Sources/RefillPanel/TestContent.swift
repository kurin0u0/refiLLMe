import Foundation
import RefillRuntime

/// How far the test of an agent has got, and what came of it.
public struct TestContent: Equatable, Sendable {
    public enum Mark: Equatable, Sendable {
        case done
        case current
        case failed
        case ahead
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public var step: ConnectionTest.Step
        public var text: String
        public var mark: Mark

        public var id: ConnectionTest.Step { step }
    }

    public var rows: [Row]
    /// What to make of it, once it is over.
    public var result: String?
    public var hasPassed: Bool

    public init(_ progress: ConnectionTest.Progress, now: Date, texts: Texts) {
        let (reached, mark): (ConnectionTest.Step?, Mark) = switch progress {
        case .at(let step): (step, .current)
        case .stuck(let step, _): (step, .failed)
        case .passed: (nil, .done)
        }
        rows = ConnectionTest.Step.allCases.map { step in
            Row(step: step, text: texts(step.text), mark: step == reached ? mark : reached.map { step < $0 } ?? true ? .done : .ahead)
        }
        switch progress {
        case .at: result = nil
        case .passed(let seconds): result = texts(.testPassed, ["seconds": String(max(1, Int(seconds.rounded())))])
        case .stuck(_, .exhausted(let resetsAt)): result = texts(.testExhausted, ["time": texts.time(resetsAt, now: now)])
        case .stuck(.quota, .tooSlow), .stuck(.send, .tooSlow): result = texts(.testTooSlowToSend)
        case .stuck(_, let trouble): result = texts(trouble.text)
        }
        hasPassed = reached == nil
    }
}

private extension ConnectionTest.Step {
    var text: Texts.Key {
        switch self {
        case .quota: .testStepQuota
        case .send: .testStepSend
        case .start: .testStepStart
        case .answer: .testStepAnswer
        }
    }
}

private extension ConnectionTest.Trouble {
    var text: Texts.Key {
        switch self {
        case .inList: .testInList
        case .exhausted: .testExhausted
        case .quotaUnreadable: .testQuotaUnreadable
        case .conversationUnreadable: .testConversationUnreadable
        case .busy: .testBusy
        case .interrupted: .testInterrupted
        case .unsettled: .testUnsettled
        case .notSaved: .bannerNotSaved
        case .notSent: .testNotSent
        case .notStarted(isTakenBack: true): .testNotStarted
        case .notStarted(isTakenBack: false): .testMayStillRun
        case .failed: .testFailed
        case .stoppedByUser: .testStoppedByUser
        case .tooSlow: .testTooSlow
        case .cancelled: .testCancelled
        }
    }
}
