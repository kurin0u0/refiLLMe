import Foundation
import RefillRuntime
import Testing
@testable import RefillPanel

@Suite("10.1: the sheet of the test button")
struct TestContentTests {
    private func content(_ progress: ConnectionTest.Progress, in language: Language = .english) -> TestContent {
        TestContent(progress, now: noon, texts: language.texts)
    }

    @Test("Shows how far it has got", arguments: [
        (.at(.quota), [.current, .ahead, .ahead, .ahead]), (.at(.start), [.done, .done, .current, .ahead]),
        (.stuck(at: .send, .notSent), [.done, .failed, .ahead, .ahead]), (.passed(after: 8.4), [.done, .done, .done, .done]),
    ] as [(ConnectionTest.Progress, [TestContent.Mark])])
    func marks(progress: ConnectionTest.Progress, marks: [TestContent.Mark]) {
        #expect(content(progress).rows.map(\.mark) == marks)
    }

    @Test("Says what came of it")
    func results() {
        #expect(content(.at(.answer)).result == nil)
        #expect(content(.passed(after: 8.4)).result == "Everything works. It took 8 s.")
        #expect(content(.passed(after: 0.2), in: .chinese).result == "一切正常，用了 1 秒。")
        #expect(content(.passed(after: 8)).hasPassed && !content(.at(.answer)).hasPassed)
        #expect(content(.stuck(at: .quota, .exhausted(until: noon + 4 * 3600 + 40 * 60)), in: .chinese).result == "额度用完了，16:40 重置。到时候再测。")
        let others: [ConnectionTest.Trouble] = [
            .inList, .quotaUnreadable, .conversationUnreadable, .busy, .interrupted, .unsettled, .notSaved, .notSent,
            .notStarted(isTakenBack: true), .notStarted(isTakenBack: false), .failed, .stoppedByUser, .tooSlow, .cancelled,
        ]
        #expect(Set(others.compactMap { content(.stuck(at: .answer, $0)).result }).count == others.count)
        // Before the message is out, too slow means something else.
        let early = [ConnectionTest.Step.quota, .send].map { content(.stuck(at: $0, .tooSlow)).result }
        #expect(early == Array(repeating: "Codex took too long to answer, so nothing was sent. Test again in a while.", count: 2))
    }
}
