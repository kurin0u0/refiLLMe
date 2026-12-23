import Foundation
import RefillCore
import Testing
@testable import RefillPanel

@Suite struct PanelContentTests {
    private func content(_ records: [Record], hold: Hold? = nil, isSaved: Bool = true, in language: Language = .english) throws -> PanelContent {
        PanelContent(snapshot(records, hold: hold, isSaved: isSaved), now: noon, texts: language.texts)
    }

    @Test("6.1: the icon has three states")
    func icon() throws {
        #expect(try content([]).icon == .idle)
        #expect(try content([.sample("a", .remindOnly, reason: .weekly)]).icon == .idle)
        #expect(try content([.sample("a", .waiting)]).icon == .waiting)
        #expect(try content([.sample("a", .waiting), .sample("b", .attention, reason: .unclear)]).icon == .attention)
        #expect(try content([], isSaved: false).icon == .attention)
    }

    @Test("6.2: where it is from, its name, what comes next and when")
    func waiting() throws {
        let row = try content([.sample("a", .waiting)]).waiting[0]
        #expect(row.title == "Tidy the garden")
        #expect(row.detail == "Codex, 5-hour limit")
        #expect(row.status == "Continues 1:00 PM")
        #expect(row.note == "in 1 h 1 min")
        #expect(row.isStatusProminent)
        #expect(row.buttons == [.skip, .continueNow])

        let chinese = try content([.sample("a", .waiting)], in: .chinese).waiting[0]
        #expect([chinese.detail, chinese.status, chinese.note] == ["Codex，5 小时额度", "13:00 继续", "还有 1 小时 1 分"])
    }

    @Test("A worked out time is marked as such")
    func estimate() throws {
        let row = try content([.sample("a", .waiting) { $0.stop.resetIsEstimate = true }]).waiting[0]
        #expect(row.status == "Continues about 1:00 PM")
        #expect(row.note == "Estimated")
    }

    @Test("After trouble it says so, with the time of the next try")
    func retries() throws {
        let unsent = try content([.sample("a", .waiting, resetsIn: -600) { $0.attempts = 1; $0.due = noon + 290 }]).waiting[0]
        #expect(unsent.status == "Continues 12:04 PM")
        #expect(unsent.note == "Not sent, trying again in 5 min")
        let unknown = try content([.sample("a", .waiting, resetsIn: -600) { $0.failedAsks = 3; $0.due = noon + 60 }]).waiting[0]
        #expect(unknown.note == "No answer yet, asking again in 1 min")
    }

    @Test("When its time has come, it says what it is waiting for", arguments: [
        (nil, "Next in line", nil), (.paused, "Paused", .paused), (.offline, "Waiting for the network", .offline),
        (.lidClosed, "Waiting for power or an open lid", .lid), (.blocked(.otherTool("x")), "On hold", .blocked),
        (.blocked(.missing), "On hold", .blocked), (.blocked(.tooOld), "On hold", .blocked), (.blocked(.incompatible), "On hold", .blocked),
    ] as [(Hold?, String, PanelContent.Banner.Kind?)])
    func held(hold: Hold?, status: String, banner: PanelContent.Banner.Kind?) throws {
        let content = try content([.sample("a", .waiting, resetsIn: -300)], hold: hold)
        #expect(content.waiting[0].status == status)
        #expect(content.banner?.kind == banner)
    }

    @Test("7.2: paused before the reset keeps the time in sight")
    func paused() throws {
        let content = try content([.sample("a", .waiting)], hold: .paused)
        #expect(content.isPaused)
        #expect(content.waiting[0].status == "Continues 1:00 PM")
        #expect(content.waiting[0].note == "Paused")
    }

    @Test("Trouble with the network is no news while nothing waits")
    func offlineWithoutWaiting() throws {
        #expect(try content([.sample("a", .done) { $0.outcome = .continued }], hold: .offline).banner == nil)
    }

    @Test("Every step has a status", arguments: [
        (.askingQuota, "Checking the quota"), (.checking, "Checking the quota"), (.sending, "Continuing"), (.verifying, "Continuing"),
        (.looking, "Continuing"), (.queued, "Queued, about to start"), (.withdrawing, "Taking it back"),
    ] as [(Phase, String)])
    func steps(phase: Phase, status: String) throws {
        let row = try content([.sample("a", phase)]).waiting[0]
        #expect(row.status == status)
        #expect(row.note == nil)
        #expect(!row.buttons.contains(.continueNow))
    }

    @Test("5.1 and 7.6: a weekly limit has its date and a button")
    func weekly() throws {
        let row = try content([.sample("a", .remindOnly, reason: .weekly, window: .weekly, resetsIn: 3.0 * 86400)]).reminders[0]
        #expect(row.detail == "Codex, weekly limit")
        #expect(row.status == "Resets Sat 12:00 PM")
        #expect(row.explanation == nil)
        #expect(row.buttons == [.continueAfterReset])
        let back = try content([.sample("a", .remindOnly, reason: .weekly, window: .weekly, resetsIn: -60)]).reminders[0]
        #expect(back.status == "Has reset")
        #expect(back.buttons == [.continueNow])
    }

    @Test("8.2: full access is marked, wherever it is listed")
    func fullAccess() throws {
        let content = try content([.sample("a", .waiting, access: .full), .sample("b", .remindOnly, reason: .fullAccess, access: .full), .sample("c", .waiting)])
        #expect(content.waiting.map(\.isFullAccess).sorted { $0 && !$1 } == [true, false])
        #expect(content.reminders[0].isFullAccess)
        #expect(content.reminders[0].explanation == nil)
    }

    @Test("Every reason is explained, in both languages", arguments: Language.allCases)
    func reasons(language: Language) throws {
        let reasons: [Reason] = [
            .turnedAway, .quotaUnreadable, .conversationUnreadable, .sendFailed, .unclear, .queuedNotStarted, .mayStillRun,
        ]
        for reason in reasons {
            let row = try content([.sample("a", .attention, reason: reason)], in: language).attention[0]
            #expect(row.explanation?.contains("{") == false && row.explanation?.contains("reason.") == false, "\(reason)")
            #expect(!row.buttons.isEmpty)
            #expect(row.canDismiss)
        }
        for reason in [Reason.stoppedBeforeSetup, .unknownOrigin, .accessUnreadable, .tooManyInARow] {
            #expect(try content([.sample("a", .remindOnly, reason: reason)], in: language).reminders[0].explanation != nil, "\(reason)")
        }
    }

    @Test("6.3: what became of the last ones, newest first", arguments: [
        (.continued, nil, "Continued 11:50 AM"), (.continued, .tooLateToStop, "Continued 11:50 AM, too late to stop"),
        (.continuedByUser, nil, "You continued it"), (.skipped, nil, "Skipped"), (.tooLate, nil, "Too long after the reset"),
        (.reminded, nil, "Only reminded"),
    ] as [(Outcome, Reason?, String)])
    func recent(outcome: Outcome, reason: Reason?, status: String) throws {
        let older = Record.sample("a", .done) { $0.outcome = .skipped; $0.since = noon - 9000 }
        let newer = Record.sample("b", .done, reason: reason) { $0.outcome = outcome }
        let recent = try content([older, newer]).recent
        #expect(recent.map(\.id.turn) == ["b", "a"])
        #expect(recent[0].status == status)
    }

    @Test("What the user has put aside is out of the way")
    func putAside() throws {
        let content = try content([.sample("a", .attention, reason: .mayStillRun) { $0.isDismissed = true }])
        #expect(content.icon == .idle)
        #expect(content.attention.isEmpty)
        #expect(content.recent.map(\.status) == ["Skipped"])
    }

    @Test("The next one to continue comes first")
    func order() throws {
        let content = try content([.sample("late", .waiting, resetsIn: 9000), .sample("soon", .waiting, resetsIn: 600), .sample("now", .queued)])
        #expect(content.waiting.map(\.id.turn) == ["now", "soon", "late"])
    }

    @Test("Not being able to save comes before everything else")
    func notSaved() throws {
        #expect(try content([.sample("a", .waiting)], hold: .paused, isSaved: false).banner?.kind == .notSaved)
    }

    @Test("Until it is set up, the icon asks for it")
    func notSetUp() {
        let content = PanelContent(snapshot([]) { $0.setUpAt = nil }, now: noon, texts: Language.english.texts)
        #expect(content.icon == .attention)
        #expect(content.banner?.kind == .notSetUp)
        #expect(content.banner?.button == "Set Up")
    }

    @Test("2.2, 2.3: another tool is named even while nothing waits")
    func rival() throws {
        let content = try content([], hold: .blocked(.otherTool("Other")))
        #expect(content.icon == .attention)
        #expect(content.banner?.text == "Other also continues Codex. Nothing is sent until you choose one.")
        #expect(content.banner?.button == "Choose")
    }

    @Test("1.2: an agent that is not installed is no news while nothing waits")
    func missing() throws {
        let content = try content([], hold: .blocked(.missing))
        #expect(content.icon == .idle)
        #expect(content.banner == nil)
    }

    @Test("The foot of the panel shows how the agents are doing, without those to come")
    func agents() {
        let health: [Agent: AgentHealth] = [.codex: AgentHealth(.ready(version: "0.180.0")), .antigravity: AgentHealth(.notSupportedYet)]
        let agents = PanelContent(snapshot([]), health: health, now: noon, texts: Language.english.texts).agents
        #expect(agents.map(\.name) == ["Codex"])
        #expect(agents.map(\.status) == ["Ready"])
    }
}

@Suite struct NoticeTextTests {
    private func text(_ kind: Notice.Kind, _ record: Record = .sample("a", .waiting), in language: Language = .english) -> NoticeText {
        NoticeText(Notice(kind, record.stop), settings: Settings(), now: noon, texts: language.texts)
    }

    @Test("6.4: the name of the conversation, and what happens next")
    func bodies() {
        let waiting = text(.waiting)
        #expect(waiting.title == "Tidy the garden")
        #expect(waiting.subtitle == "Codex")
        #expect(waiting.body == "The 5-hour limit is used up. This continues by itself at 1:00 PM.")
        #expect(waiting.button == .skip)
        #expect(text(.waiting, in: .chinese).body == "5 小时额度用完了，13:00 自动继续。")

        let weekly = Record.sample("a", .remindOnly, window: .weekly, resetsIn: 3.0 * 86400)
        #expect(text(.onlyReminding(.weekly), weekly, in: .chinese).body == "周额度用完了，周六 12:00 重置。不会自动继续。")
        #expect(text(.onlyReminding(.weekly), weekly).button == .continueAfterReset)
        #expect(text(.onlyReminding(.fullAccess), in: .chinese).body == "5 小时额度用完了，13:00 重置。这个对话有完全访问权限，不会自动继续。")
        #expect(text(.needsAttention(.queuedNotStarted), in: .chinese).body == "要你看一下：已排队，等你打开对话。")
        #expect(text(.stillExhausted, in: .chinese).body == "额度还没回来，还要等 1 小时。")
    }

    @Test("2.2: another tool is named, and so is the agent it looks after")
    func rival() {
        let text = NoticeText(.otherTool("Other"), .codex, texts: Language.english.texts)
        #expect(text.title == "Codex")
        #expect(text.body == "Other also continues Codex. Nothing is sent until you choose one.")
    }
}

@Suite struct QuitQuestionTests {
    @Test("7.5: asks before quitting only while a conversation waits", arguments: Language.allCases)
    func asks(language: Language) throws {
        let texts = language.texts
        #expect(QuitQuestion(snapshot([]), texts: texts) == nil)
        #expect(QuitQuestion(snapshot([.sample("a", .remindOnly, reason: .weekly), .sample("b", .attention, reason: .unclear)]), texts: texts) == nil)
        for phase in [Phase.waiting, .checking, .queued] {
            let question = try #require(QuitQuestion(snapshot([.sample("a", phase)]), texts: texts))
            #expect(question.quit == texts(.quit))
        }
        #expect(QuitQuestion(snapshot([.sample("a", .waiting)], hold: .paused), texts: texts) != nil)
        #expect(QuitQuestion(.message, texts: texts) != QuitQuestion(.unsavedList, texts: texts))
    }
}
