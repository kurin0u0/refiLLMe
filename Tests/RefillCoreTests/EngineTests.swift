import Foundation
import Testing
@testable import RefillCore

private let t1 = StopID.turn("t1")
private let t2 = StopID.turn("t2")

// The numbers E1 to E18 are the ones in docs/codex-auto-continue/tdd-opus.md.

@Suite struct HappyPath {
    @Test("E1: stop, wait, ask, check, send, new turn")
    func continuesOnce() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.notices == [.waiting])
        #expect(bench.engine.nextDue() == Bench.start + 3660)

        #expect(bench.wait(3659) == [])
        #expect(bench.wait(1) == [.askQuota(.codex)])
        #expect(bench.on(.quota(.codex, .available)) == [.askMovedOn(t1, conversation: "c1", since: Bench.start)])
        #expect(bench.on(.movedOn(t1, .no)) == [.send(t1, conversation: "c1")])
        #expect(bench.phase(t1) == .sending)
        #expect(bench.on(.sent(t1, .queued(item: "q1"))) == [])
        #expect(bench.phase(t1) == .queued)

        bench.wait(5)
        #expect(bench.on(.turn("t2", at: bench.now)) == [.look(t1, conversation: "c1")])
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == .continued)
        #expect(bench.notices == [.waiting, .continued])
        #expect(bench.engine.state.chains["c1"]?.inARow == 1)
        bench.on(.turnEnded(.codex, conversation: "c1", turn: "t2"))
        #expect(bench.engine.nextDue() == nil)
    }

    @Test("E2: not back yet, so wait for the new time")
    func waitsAgain() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        let later = bench.now + 1800
        #expect(bench.on(.quota(.codex, .exhausted(.fiveHour, resetsAt: later))) == [])
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.engine.nextDue() == later + 60)
        bench.wait(1860)
        #expect(bench.phase(t1) == .askingQuota)
    }

    @Test("A reset time in the past does not turn into a tight loop")
    func doesNotSpin() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .exhausted(.fiveHour, resetsAt: bench.now - 5)))
        #expect(bench.engine.nextDue() == bench.now + 60)
    }
}

@Suite struct Quota {
    @Test("E3: five hours are back, but the week is used up")
    func weeklyWins() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.on(.continueAfterReset(t1))
        bench.wait(3660)
        let monday = bench.now + 3 * 86400
        bench.on(.quota(.codex, .exhausted(.weekly, resetsAt: monday)))
        #expect(bench.phase(t1) == .remindOnly)
        #expect(bench.reason(t1) == .weekly)
        #expect(bench.engine.record(t1)?.stop.resetsAt == monday)
        #expect(bench.notices == [.waiting, .onlyReminding(.weekly)])
        bench.wait(4 * 86400)
        #expect(bench.sends(t1) == 0)
    }

    @Test("E3: with the setting on, it waits for the week instead")
    func waitsForTheWeek() {
        var bench = Bench { $0.continuesAfterWeekly = true }
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        let monday = bench.now + 3 * 86400
        bench.on(.quota(.codex, .exhausted(.weekly, resetsAt: monday)))
        #expect(bench.phase(t1) == .waiting)
        bench.reachSending(t1)
        #expect(bench.now == monday + 60)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E4: no answer for 20 minutes online means asking the user, never sending blind")
    func givesUpAsking() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        let first = bench.now
        while bench.phase(t1) != .attention {
            #expect(bench.phase(t1) == .askingQuota)
            bench.on(.quota(.codex, .unreadable("changed")))
            if bench.phase(t1) == .waiting { bench.wait(60) }
        }
        #expect(bench.now.timeIntervalSince(first) == 1200)
        #expect(bench.reason(t1) == .quotaUnreadable)
        #expect(bench.sends(t1) == 0)
        #expect(bench.notices.last == .needsAttention(.quotaUnreadable))
    }

    @Test("E4: time offline does not count")
    func offlineDoesNotCount() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .unreadable("timeout")))
        bench.on(Surroundings(isOnline: false))
        bench.wait(3600)
        #expect(bench.phase(t1) == .waiting)
        bench.on(Surroundings())
        #expect(bench.phase(t1) == .askingQuota)
        bench.on(.quota(.codex, .unreadable("timeout")))
        #expect(bench.phase(t1) == .waiting)
    }

    @Test("E4: neither does a pause or a closed lid")
    func pauseDoesNotCount() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .unreadable("timeout")))
        bench.on(.setPaused(true))
        bench.wait(7200)
        bench.on(.setPaused(false))
        bench.on(.quota(.codex, .unreadable("timeout")))
        #expect(bench.phase(t1) == .waiting)

        bench.on(Surroundings(isOnPower: false, isLidClosed: true))
        bench.wait(7200)
        bench.on(Surroundings())
        bench.on(.quota(.codex, .unreadable("timeout")))
        #expect(bench.phase(t1) == .waiting)
        #expect(!bench.notices.contains(.needsAttention(.quotaUnreadable)))
    }

    @Test("E4: when only the conversation cannot be read, the user hears of it after 20 minutes too")
    func givesUpOnTheConversation() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        let first = bench.now
        while bench.phase(t1) == .askingQuota, bench.now.timeIntervalSince(first) < 7200 {
            bench.on(.quota(.codex, .available))
            bench.on(.movedOn(t1, .unreadable("changed")))
            if bench.phase(t1) == .waiting { bench.wait(60) }
        }
        #expect(bench.now.timeIntervalSince(first) == 1200)
        #expect(bench.reason(t1) == .conversationUnreadable)
        #expect(bench.sends(t1) == 0)
        #expect(bench.notices.last == .needsAttention(.conversationUnreadable))
    }

    @Test("An answer that never comes counts as unreadable")
    func lostAnswer() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.wait(Timing().answerLimit)
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.engine.record(t1)?.failedAsks == 1)
    }
}

@Suite struct Sending {
    @Test("E5: the user was faster")
    func userWasFaster() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .available))
        bench.on(.movedOn(t1, .yes(NewTurn(id: "t2", startedAt: bench.now, starter: .user))))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.sends(t1) == 0)
    }

    @Test("E5: an answer from before a pause does not count after it")
    func lateAnswer() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .available))
        let before = bench.numbers[t1]!
        bench.on(.setPaused(true))
        // The user goes on by hand, and the log has not told us yet.
        bench.on(.setPaused(false))
        bench.on(.quota(.codex, .available))
        #expect(bench.phase(t1) == .checking)

        #expect(bench.on(.answer(before, .movedOn(.no))) == [])
        #expect(bench.phase(t1) == .checking)
        bench.on(.movedOn(t1, .yes(NewTurn(id: "t2", startedAt: bench.now, starter: .user))))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.sends(t1) == 0)
    }

    @Test("An answer counts once, and only while it is waited for")
    func answersOnce() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        let number = bench.numbers[t1]!
        bench.wait(Timing().answerLimit)
        #expect(bench.phase(t1) == .verifying)
        #expect(bench.on(.answer(number, .sent(.notStarted("late")))) == [])
        #expect(bench.phase(t1) == .verifying)
        #expect(bench.on(.answer(0, .quota(.available))) == [])
    }

    @Test("E5: seen in the log while still waiting")
    func userContinuedWhileWaiting() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(60)
        bench.on(.turn("t2", at: bench.now, by: .user))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.notices == [.waiting])
    }

    @Test("E6: the command never ran, five tries five minutes apart")
    func retriesWhenNothingWentOut() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        for attempt in 1...5 {
            bench.reachSending(t1)
            #expect(bench.sends(t1) == attempt)
            let sentAt = bench.now
            bench.on(.sent(t1, .notStarted("no such file")))
            if attempt < 5 { #expect(bench.engine.record(t1)?.due == sentAt + 300) }
        }
        #expect(bench.phase(t1) == .attention)
        #expect(bench.reason(t1) == .sendFailed)
        bench.wait(86400)
        #expect(bench.sends(t1) == 5)
    }

    @Test("E7: the command failed, but the message is in the queue")
    func failedButQueued() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        #expect(bench.on(.sent(t1, .failed("exit 101"))) == [])
        #expect(bench.wait(30) == [.look(t1, conversation: "c1")])
        bench.on(.looked(t1, .found(item: "q7")))
        #expect(bench.phase(t1) == .queued)
        #expect(bench.engine.record(t1)?.queueItem == "q7")
        #expect(bench.sends(t1) == 1)
    }

    @Test("E7: the command failed and the queue is empty, so try again")
    func failedAndMissing() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .failed("exit 1")))
        bench.wait(30)
        bench.on(.looked(t1, .missing))
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.engine.record(t1)?.due == bench.now + 300)
        bench.reachSending(t1)
        #expect(bench.sends(t1) == 2)
    }

    @Test("E7: the command failed and the queue cannot be read three times in a row, so ask the user")
    func failedAndUnreadable() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .failed("exit 1")))
        bench.wait(30)
        for _ in 1...2 {
            bench.on(.looked(t1, .unreadable("no such method")))
            #expect(bench.phase(t1) == .verifying)
            #expect(bench.wait(60) == [.look(t1, conversation: "c1")])
        }
        bench.on(.looked(t1, .unreadable("no such method")))
        #expect(bench.reason(t1) == .unclear)
        bench.wait(86400)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E7, E8: a queue that can only be read a little later still tells whether the message is there", arguments: [
        SendResult.failed("exit 1"), .unclear("timeout"),
    ])
    func readableLater(result: SendResult) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, result))
        bench.wait(30)
        bench.on(.looked(t1, .unreadable("busy")))
        bench.wait(60)
        var other = bench
        bench.on(.looked(t1, .found(item: "q1")))
        #expect(bench.phase(t1) == .queued)

        // Not there: sent again only when the command has said that it failed.
        other.on(.looked(t1, .missing))
        #expect(other.phase(t1) == (result == .failed("exit 1") ? .waiting : .attention))
        #expect(other.sends(t1) == 1)
    }

    @Test("E7: being offline does not make reading the queue go on for ever")
    func unreadableOffline() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .failed("exit 1")))
        bench.wait(30)
        for _ in 1...3 {
            bench.on(Surroundings(isOnline: false))
            bench.on(.looked(t1, .unreadable("no such method")))
            bench.wait(60)
        }
        #expect(bench.reason(t1) == .unclear)
    }

    @Test("E11: a message that is not wanted any more, and a queue that cannot be read: say so at once")
    func unwantedAndUnreadable() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .unclear("timeout")))
        bench.wait(30)
        bench.on(.skip(t1))
        bench.on(.looked(t1, .unreadable("no such method")))
        #expect(bench.reason(t1) == .mayStillRun)
    }

    @Test("E8: cut short and not in the queue is still not proof")
    func unclearIsNotRetried() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .unclear("timeout")))
        bench.wait(30)
        bench.on(.looked(t1, .missing))
        #expect(bench.reason(t1) == .unclear)
        bench.wait(86400)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E8: a turn that shows up while it is unclear is ours")
    func unclearThenTurn() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .unclear("timeout")))
        // Whose turn is it? Ours, unless the message is still in the queue.
        #expect(bench.on(.turn("t2", at: bench.now + 1, by: .unknown)) == [.look(t1, conversation: "c1")])
        // Too early to be sure.
        bench.on(.looked(t1, .missing))
        #expect(bench.phase(t1) == .verifying)
        #expect(bench.wait(30) == [.look(t1, conversation: "c1")])
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == .continued)

        var other = Bench()
        other.on(.stopped(.sample()))
        other.reachSending(t1)
        other.on(.sent(t1, .unclear("timeout")))
        other.on(.turn("t2", at: other.now + 1, by: .unknown))
        #expect(other.on(.looked(t1, .found(item: "q1"))) == [.withdraw(t1, conversation: "c1", item: "q1")])
        other.on(.withdrawn(t1, .withdrawn))
        #expect(other.outcome(t1) == .continuedByUser)
    }

    @Test("E9: a restart in the middle of sending never sends again")
    func crashWhileSending() throws {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)

        let saved = try JSONEncoder().encode(bench.engine.state)
        let state = try JSONDecoder().decode(State.self, from: saved)
        bench.engine = Engine(state: state, settings: bench.engine.settings)
        bench.now += 5
        #expect(bench.on(.launched) == [])
        #expect(bench.phase(t1) == .verifying)
        bench.on(.caughtUp(.codex))
        #expect(bench.wait(30) == [.look(t1, conversation: "c1")])
        bench.on(.looked(t1, .missing))
        #expect(bench.reason(t1) == .unclear)
        bench.wait(86400)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E10: queued without a turn: wake quietly, wake normally, then say so")
    func wakesInSteps() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: "q1")))
        #expect(bench.wait(19) == [])
        #expect(bench.wait(1) == [.wake(t1, conversation: "c1", quietly: true)])
        #expect(bench.wait(40) == [.wake(t1, conversation: "c1", quietly: false)])
        #expect(bench.wait(40) == [.notify(Notice(.needsAttention(.queuedNotStarted), .sample()))])

        // Hours later the user opens the conversation and the message runs.
        bench.wait(7200)
        bench.continues(t1, with: "t2")
        #expect(bench.outcome(t1) == .continued)
        #expect(bench.sends(t1) == 1)
    }
}

@Suite struct TakingBack {
    /// One message in the queue, no turn yet.
    private func queued() -> Bench {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: "q1")))
        return bench
    }

    @Test("E11: skip takes the message out of the queue first")
    func skip() {
        var bench = queued()
        #expect(bench.on(.skip(t1)) == [.withdraw(t1, conversation: "c1", item: "q1")])
        #expect(bench.phase(t1) == .withdrawing)
        #expect(!bench.engine.isSettled)
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .skipped)
        #expect(bench.engine.isSettled)
    }

    @Test("E11: pause takes it back and continues after the pause")
    func pause() {
        var bench = queued()
        bench.on(.setPaused(true))
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.engine.nextDue() == nil)
        #expect(bench.wait(3600) == [])
        #expect(bench.on(.setPaused(false)) == [.askQuota(.codex)])
    }

    @Test("E11: quitting takes it back too, and the next launch waits on")
    func quit() {
        var bench = queued()
        #expect(bench.on(.setQuitting(true)) == [.withdraw(t1, conversation: "c1", item: "q1")])
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.engine.isSettled)
        #expect(bench.phase(t1) == .waiting)
        #expect(!bench.engine.state.isPaused)
        #expect(bench.on(.launched) == [])
        #expect(bench.on(.caughtUp(.codex)) == [.askQuota(.codex)])
    }

    @Test("E11: the user wants to quit and then stays, so everything goes on")
    func stays() {
        var bench = queued()
        bench.on(.setQuitting(true))
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.wait(3600) == [])
        #expect(bench.on(.setQuitting(false)) == [.askQuota(.codex)])
    }

    @Test("E11: the user continues by hand while ours is queued")
    func userWasFaster() {
        var bench = queued()
        #expect(bench.on(.turn("t2", at: bench.now, by: .user)) == [.withdraw(t1, conversation: "c1", item: "q1")])
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.engine.state.chains["c1"] == nil)
    }

    @Test("E11: a message the user had queued came first, so ours is not needed any more")
    func usersMessageWasFirst() {
        var bench = queued()
        #expect(bench.on(.turn("t2", at: bench.now)) == [.look(t1, conversation: "c1")])
        #expect(bench.on(.looked(t1, .found(item: "q1"))) == [.withdraw(t1, conversation: "c1", item: "q1")])
        // The log tells it once more. By now we know better.
        #expect(bench.on(.turn("t2", at: bench.now)) == [])
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.engine.state.chains["c1"] == nil)
        #expect(bench.notices == [.waiting])
    }

    @Test("E11: a message the user had queued came first, and ours cannot be taken back")
    func usersMessageWasFirstAndOursStays() {
        var bench = queued()
        bench.on(.turn("t2", at: bench.now))
        bench.on(.looked(t1, .found(item: "q1")))
        bench.on(.withdrawn(t1, .failed("no such method")))
        #expect(bench.reason(t1) == .mayStillRun)
    }

    @Test("E11: a message the user had queued came first, and ours followed before it could be taken back")
    func oursFollowed() {
        var bench = queued()
        bench.on(.turn("t2", at: bench.now))
        bench.on(.looked(t1, .found(item: "q1")))
        bench.wait(5)
        bench.on(.withdrawn(t1, .gone))
        #expect(bench.phase(t1) == .queued)
        bench.continues(t1, with: "t3")
        #expect(bench.outcome(t1) == .continued)
        #expect(bench.engine.state.chains["c1"]?.startedTurn == "t3")
    }

    @Test("E11: with a new turn and a queue that cannot be read, ask again before saying whose turn it is")
    func queueCannotBeRead() {
        var bench = queued()
        bench.on(.turn("t2", at: bench.now))
        bench.on(.looked(t1, .unreadable("no such method")))
        #expect(bench.outcome(t1) == nil)
        #expect(bench.wait(60) == [.look(t1, conversation: "c1")])
        var other = bench
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == .continued)

        // The turn was one the user had queued, and ours is still waiting.
        other.on(.looked(t1, .unreadable("no such method")))
        #expect(other.wait(60) == [.look(t1, conversation: "c1")])
        var third = other
        #expect(other.on(.looked(t1, .found(item: "q1"))) == [.withdraw(t1, conversation: "c1", item: "q1")])
        other.on(.withdrawn(t1, .withdrawn))
        #expect(other.outcome(t1) == .continuedByUser)

        third.on(.looked(t1, .unreadable("no such method")))
        #expect(third.reason(t1) == .mayStillRun)
        #expect(third.wait(86400) == [])
    }

    @Test("E11: say so when it cannot be taken back")
    func cannotTakeBack() {
        var bench = queued()
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .failed("no such method")))
        #expect(bench.reason(t1) == .mayStillRun)
        #expect(bench.notices.last == .needsAttention(.mayStillRun))
    }

    @Test("E11: once told that it may still run, the user is not told again and can put it aside")
    func dismissed() {
        var bench = queued()
        bench.on(.setPaused(true))
        bench.on(.withdrawn(t1, .failed("no such method")))
        #expect(bench.notices.last == .needsAttention(.mayStillRun))
        bench.on(.setPaused(false))
        bench.on(.setPaused(true))
        #expect(bench.on(.withdrawn(t1, .failed("no such method"))) == [])
        #expect(bench.reason(t1) == .mayStillRun)

        #expect(bench.on(.skip(t1)) == [.withdraw(t1, conversation: "c1", item: "q1")])
        #expect(bench.on(.withdrawn(t1, .failed("no such method"))) == [])
        #expect(bench.engine.record(t1)?.isPending == false)
        #expect(bench.engine.state.recent().map(\.id) == [t1])

        // When it does run after all, that is news again.
        bench.on(.turn("t2", at: bench.now))
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == .continued)
        #expect(bench.notices.last == .continued)
    }

    @Test("E11: put aside, it still keeps a second message away, even a month later")
    func dismissedLongAgo() {
        var bench = queued()
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .failed("no such method")))
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .failed("no such method")))
        bench.wait(31 * 86400)
        bench.on(.stopped(.sample("t2", at: bench.now, resetsIn: 7200)))
        bench.on(.withdrawn(t1, .failed("no such method")))
        #expect(bench.reason(t2) == .mayStillRun)
        bench.wait(9000)
        #expect(bench.sends(t2) == 0)
    }

    @Test("E11: put aside, it still keeps a second message away from the conversation", arguments: [false, true])
    func dismissedThenStoppedAgain(isStoppedFirst: Bool) {
        var bench = queued()
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .failed("no such method")))
        bench.on(.skip(t1))
        let second = QuotaStop.sample("t2", at: bench.now + 5, resetsIn: 7200)
        if isStoppedFirst {
            // While the last attempt to take it back is still under way.
            bench.wait(6)
            bench.on(.stopped(second))
        } else {
            bench.on(.withdrawn(t1, .failed("no such method")))
            bench.wait(6)
            #expect(bench.on(.stopped(second)).contains(.withdraw(t1, conversation: "c1", item: "q1")))
        }
        bench.on(.withdrawn(t1, .failed("no such method")))
        #expect(bench.outcome(t1) == .skipped)
        #expect(bench.reason(t2) == .mayStillRun)
        #expect(bench.notices.last == .needsAttention(.mayStillRun))
        bench.wait(9000)
        #expect(bench.sends(t2) == 0)
    }

    @Test("E11: put aside and then taken back after all, so the next stop is continued as usual")
    func dismissedThenTakenBack() {
        var bench = queued()
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .failed("no such method")))
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .failed("no such method")))
        bench.wait(6)
        bench.on(.stopped(.sample("t2", at: bench.now, resetsIn: 7200)))
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .skipped)
        bench.reachSending(t2)
        #expect(bench.sends(t2) == 1)
    }

    @Test("E11: already taken by the agent: its turn follows, or the user is told")
    func alreadyGone() {
        var bench = queued()
        bench.on(.skip(t1))
        bench.on(.withdrawn(t1, .gone))
        #expect(bench.wait(39).isEmpty)
        #expect(bench.wait(1) == [.notify(Notice(.needsAttention(.mayStillRun), .sample()))])

        var other = queued()
        other.on(.skip(t1))
        other.on(.withdrawn(t1, .gone))
        other.continues(t1, with: "t2")
        #expect(other.outcome(t1) == .continued)
        #expect(other.reason(t1) == .tooLateToStop)
    }

    @Test("E11: a stop during sending is acted on once the answer is in")
    func pauseWhileSending() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        #expect(bench.on(.setPaused(true)) == [])
        #expect(!bench.engine.isSettled)
        #expect(bench.on(.sent(t1, .queued(item: "q1"))) == [.withdraw(t1, conversation: "c1", item: "q1")])
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.phase(t1) == .waiting)

        var other = Bench()
        other.on(.stopped(.sample()))
        other.reachSending(t1)
        other.on(.skip(t1))
        other.on(.sent(t1, .notStarted("no such file")))
        #expect(other.outcome(t1) == .skipped)
    }

    /// Queued, woken twice, and still no turn.
    private func stuckInQueue(item: String?) -> Bench {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: item)))
        bench.wait(100)
        #expect(bench.reason(t1) == .queuedNotStarted)
        bench.log = []
        return bench
    }

    @Test("E11: pause and quit also take back a message nobody has picked up", arguments: [Event.setPaused(true), .setQuitting(true)])
    func holdsStuckOnes(event: Event) {
        var bench = stuckInQueue(item: "q1")
        #expect(bench.on(event) == [.withdraw(t1, conversation: "c1", item: "q1")])
        #expect(!bench.engine.isSettled)
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.engine.isSettled)
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.reason(t1) == nil)
        bench.wait(3600)
        #expect(bench.sends(t1) == 0)
    }

    @Test("E11: the user continues while ours is stuck in the queue under a name we do not know")
    func userContinuesPastStuckOne() {
        var bench = stuckInQueue(item: nil)
        #expect(bench.on(.turn("mine", at: bench.now, by: .user)) == [.withdraw(t1, conversation: "c1", item: nil)])
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .continuedByUser)
    }

    /// Cut short while sending, and nothing in the queue.
    private func unclear() -> Bench {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .unclear("cut short")))
        bench.wait(30)
        bench.on(.looked(t1, .missing))
        #expect(bench.reason(t1) == .unclear)
        return bench
    }

    @Test("E8: leaving Codex to another tool and coming back does not forget an unclear send")
    func unmanagedKeepsUnclear() {
        var bench = unclear()
        var settings = bench.engine.settings
        settings.unmanaged = [.codex]
        bench.on(.changeSettings(settings))
        bench.on(.withdrawn(t1, .gone))
        #expect(bench.outcome(t1) == .skipped)

        settings.unmanaged = []
        bench.on(.changeSettings(settings))
        bench.on(.launched)
        bench.on(.caughtUp(.codex))
        #expect(bench.on(.stopped(.sample())) == [])
        bench.wait(7200)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E8: a pause does not make an unclear send any clearer")
    func pauseKeepsUnclear() {
        var bench = unclear()
        bench.on(.setPaused(true))
        bench.on(.withdrawn(t1, .gone))
        #expect(bench.phase(t1) == .attention)
        #expect(bench.reason(t1) == .unclear)
        bench.on(.setPaused(false))
        bench.wait(7200)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E11: a pause or quitting while a skipped message is taken back leaves it skipped", arguments: [Event.setPaused(true), .setQuitting(true)])
    func skipOutlivesHold(event: Event) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: "q1")))
        bench.on(.skip(t1))
        bench.on(event)
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .skipped)

        bench.on(.setPaused(false))
        bench.on(.launched)
        bench.on(.caughtUp(.codex))
        bench.wait(7200)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E11: called off while the command runs, it is looked for as soon as the command has ended", arguments: [
        SendResult.failed("exit 101"), .unclear("cut short"),
    ])
    func cancelWhileSending(result: SendResult) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        #expect(bench.on(.setPaused(true)) == [])
        #expect(bench.on(.sent(t1, result)) == [.look(t1, conversation: "c1")])
        #expect(bench.on(.looked(t1, .found(item: "q3"))) == [.withdraw(t1, conversation: "c1", item: "q3")])
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E11: a message whose whereabouts are not known is looked for at once, and again later", arguments: [
        (SendResult.failed("exit 101"), Outcome.skipped as Outcome?), (.unclear("cut short"), nil),
    ])
    func cancelWhileVerifying(result: SendResult, outcome: Outcome?) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, result))
        bench.wait(5)
        #expect(bench.on(.skip(t1)) == [.look(t1, conversation: "c1")])
        bench.wait(2)
        bench.on(.looked(t1, .missing))
        #expect(!bench.engine.isSettled)
        #expect(bench.wait(22) == [])
        #expect(bench.wait(1) == [.look(t1, conversation: "c1")])
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == outcome)
        if outcome == nil { #expect(bench.reason(t1) == .mayStillRun) }

        var other = Bench()
        other.on(.stopped(.sample()))
        other.reachSending(t1)
        other.on(.sent(t1, result))
        other.on(.setPaused(true))
        #expect(other.on(.looked(t1, .found(item: "q3"))) == [.withdraw(t1, conversation: "c1", item: "q3")])
        other.on(.withdrawn(t1, .withdrawn))
        #expect(other.phase(t1) == .waiting)
    }

    @Test("E11: a command that has not started yet can still be called off")
    func isWanted() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        let number = bench.numbers[t1]!
        #expect(bench.engine.isWanted(number))
        #expect(!bench.engine.isWanted(number - 1))
        bench.on(.setPaused(true))
        #expect(!bench.engine.isWanted(number))
        bench.on(.sent(t1, .notStarted("no longer wanted")))
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.engine.record(t1)?.attempts == 0)
    }

    // MARK: The conversation stops again while a message is out

    @Test("E11: the user continued and ran out as well, and we hear of the stop first")
    func stopBeforeTurn() {
        var bench = queued()
        let second = QuotaStop.sample("t2", at: bench.now + 5, resetsIn: 7200)
        bench.wait(6)
        #expect(bench.on(.stopped(second)) == [.withdraw(t1, conversation: "c1", item: "q1"), .notify(Notice(.waiting, second))])
        bench.on(.turn("t2", at: bench.now - 4, by: .user))
        bench.on(.withdrawn(t1, .withdrawn))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.phase(t2) == .waiting)
        #expect(bench.engine.state.chains["c1"] == nil)

        bench.reachSending(t2)
        #expect(bench.sends(t1) == 1)
        #expect(bench.sends(t2) == 1)
    }

    @Test("E11: the other way round, the stop must not hide a message that is still being taken back")
    func stopWhileWithdrawing() {
        var bench = queued()
        bench.on(.turn("t2", at: bench.now + 1, by: .user))
        #expect(bench.phase(t1) == .withdrawing)
        bench.wait(5)
        bench.on(.stopped(.sample("t2", at: bench.now)))
        #expect(bench.phase(t1) == .withdrawing)

        // It stays in the queue. The new stop must not get a second one.
        bench.on(.withdrawn(t1, .failed("no answer")))
        #expect(bench.outcome(t1) == .continuedByUser)
        #expect(bench.reason(t2) == .mayStillRun)
        #expect(bench.notices.last == .needsAttention(.mayStillRun))
        bench.wait(7200)
        #expect(bench.sends(t2) == 0)

        // The user wants to go on: the old message will do.
        #expect(bench.on(.continueNow(t2)) == [.look(t2, conversation: "c1")])
        bench.on(.looked(t2, .found(item: "q1")))
        #expect(bench.phase(t2) == .queued)
        bench.continues(t2, with: "t3")
        #expect(bench.outcome(t2) == .continued)
        #expect(bench.sends(t2) == 0)
    }

    @Test("E11: a new stop waits until the message for the one before is accounted for")
    func waitsForEarlier() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.wait(5)
        // Its quota is back already.
        bench.on(.stopped(.sample("t2", at: bench.now, resetsIn: -120)))
        #expect(bench.phase(t1) == .sending)
        #expect(bench.phase(t2) == .waiting)
        #expect(bench.engine.nextDue() == bench.engine.record(t1)?.due)

        #expect(bench.on(.sent(t1, .queued(item: "q1"))) == [.withdraw(t1, conversation: "c1", item: "q1")])
        #expect(bench.engine.nextDue() == bench.engine.record(t1)?.due)
        #expect(bench.on(.withdrawn(t1, .withdrawn)) == [.askQuota(.codex)])
        #expect(bench.phase(t2) == .askingQuota)
    }

    @Test("E11: ours started before the user's turn, so there is nothing to worry about")
    func ranBefore() {
        var bench = queued()
        bench.on(.turn("t3", at: bench.now + 9, by: .user))
        bench.on(.withdrawn(t1, .gone))
        #expect(bench.phase(t1) == .queued)
        #expect(bench.wait(40) == [])
        #expect(bench.outcome(t1) == .continuedByUser)
    }

    @Test("A restart while taking back asks again")
    func restartWhileWithdrawing() {
        var bench = queued()
        bench.on(.skip(t1))
        bench.engine = Engine(state: bench.engine.state, settings: bench.engine.settings)
        #expect(bench.on(.launched) == [.withdraw(t1, conversation: "c1", item: "q1")])
    }
}

@Suite struct Launching {
    @Test("E9: what happened while the app was closed comes first")
    func catchesUp() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(60)
        bench.engine = Engine(state: bench.engine.state, settings: bench.engine.settings)
        bench.now += 7200
        #expect(bench.on(.launched) == [])
        #expect(bench.engine.nextDue() == nil)
        // Its access can no longer be read.
        bench.on(.stopped(.sample(access: .unreadable)))
        #expect(bench.on(.caughtUp(.codex)) == [])
        #expect(bench.phase(t1) == .remindOnly)

        var other = Bench()
        other.on(.stopped(.sample()))
        other.now += 7200
        other.on(.launched)
        #expect(other.on(.caughtUp(.antigravity)) == [])
        #expect(other.on(.caughtUp(.codex)) == [.askQuota(.codex)])
    }

    /// Our message was on its way when the app was closed, two hours ago.
    private func reopened(in phase: Phase, _ change: (inout Record) -> Void = { _ in }) -> Bench {
        var record = Record(stop: .sample(), phase: phase, since: Bench.start + 3660, due: Bench.start + 3700)
        record.queueItem = "q1"
        change(&record)
        var state = State()
        state.records = [record]
        var bench = Bench()
        bench.engine = Engine(state: state, settings: bench.engine.settings)
        bench.now += 3660 + 7200
        return bench
    }

    @Test("E9: nobody opens the conversation or looks for the message before it is known what has become of it", arguments: [
        (Phase.queued, Step.wake(t1, conversation: "c1", quietly: true)), (.verifying, .look(t1, conversation: "c1")),
    ])
    func knowsFirst(phase: Phase, next: Step) {
        var bench = reopened(in: phase)
        #expect(bench.on(.launched) == [])
        #expect(bench.on(.tick) == [])
        #expect(bench.engine.nextDue() == nil)
        // It has started a turn in the meantime.
        bench.on(.turn("t2", at: Bench.start + 3670))
        bench.on(.caughtUp(.codex))
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == .continued)
        #expect(bench.notices == [.continued])

        // Nothing has happened, so the work goes on where it was.
        var other = reopened(in: phase)
        other.on(.launched)
        #expect(other.on(.caughtUp(.codex)) == [next])
    }

    @Test("E19: the choice to leave Codex to another tool was saved, but not the list without its conversations")
    func leftToOther() {
        for (phase, steps) in [(Phase.waiting, []), (.queued, [.withdraw(t1, conversation: "c1", item: "q1")])] as [(Phase, [Step])] {
            var bench = reopened(in: phase)
            bench.engine = Engine(state: bench.engine.state, settings: Bench { $0.unmanaged = [.codex] }.engine.settings)
            #expect(bench.on(.launched) == steps)
            bench.on(.withdrawn(t1, .withdrawn))
            bench.on(.caughtUp(.codex))
            #expect(bench.wait(7200) == [])
            #expect(bench.engine.state.records.filter(\.isActive) == [])
        }
    }

    @Test("E9: a message is taken back at once, whatever has happened")
    func takesBackAtOnce() {
        var bench = reopened(in: .withdrawing) { $0.cancellation = .skipped }
        #expect(bench.on(.launched) == [.withdraw(t1, conversation: "c1", item: "q1")])
        #expect(bench.engine.nextDue() != nil)
    }
}

@Suite struct Several {
    @Test("E12: one after another, earliest stop first, and a failure does not block the rest")
    func inOrder() {
        var bench = Bench()
        let later = QuotaStop.sample("t2", in: "c2", at: Bench.start + 10, resetsIn: 3590)
        bench.on(.stopped(later))
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        #expect(bench.phase(t1) == .askingQuota)
        #expect(bench.phase(t2) == .waiting)
        bench.on(.quota(.codex, .available))
        bench.on(.movedOn(t1, .no))
        // The first one fails and tries again in five minutes; the second goes ahead at once.
        #expect(bench.on(.sent(t1, .notStarted("no such file"))) == [.askQuota(.codex)])
        #expect(bench.phase(t2) == .askingQuota)
        bench.on(.quota(.codex, .available))
        #expect(bench.on(.movedOn(t2, .no)) == [.send(t2, conversation: "c2")])
        bench.on(.sent(t2, .queued(item: "q2")))
        bench.wait(300)
        #expect(bench.phase(t1) == .askingQuota)
    }

    @Test("E17: the list shows the last 20 finished ones, but none is forgotten while its log may come back")
    func remembersFinished() {
        var bench = Bench()
        for number in 0..<31 {
            bench.on(.stopped(.sample("x\(number)", in: "c\(number)", at: bench.now)))
            bench.now += 1
            bench.on(.skip(.turn("x\(number)")))
        }
        #expect(bench.engine.state.recent().map(\.id.turn) == (11..<31).reversed().map { "x\($0)" })

        // After a restart the logs tell everything again.
        #expect(bench.on(.stopped(.sample("x0", in: "c0"))) == [])
        #expect(bench.outcome(.turn("x0")) == .skipped)

        bench.now += 31 * 86400
        bench.on(.tick)
        #expect(bench.engine.state.records.isEmpty)
    }

    @Test("E17: the same stop seen again does not start over")
    func sameStopAgain() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.on(.skip(t1))
        #expect(bench.on(.stopped(.sample())) == [])
        #expect(bench.outcome(t1) == .skipped)
    }

    @Test("A subtask reports the stop first, then the main conversation does")
    func mergesReports() {
        var bench = Bench()
        bench.on(.stopped(.sample(at: Bench.start + 40, resetsIn: 3000)))
        #expect(bench.on(.stopped(.sample(access: .full))) == [])
        let record = bench.engine.record(t1)
        #expect(record?.stop.stoppedAt == Bench.start)
        #expect(record?.stop.resetsAt == Bench.start + 3600)
        #expect(record?.phase == .remindOnly)
        #expect(record?.reason == .fullAccess)
    }
}

@Suite struct UserWishes {
    @Test("What Codex said about the reset is not undone by the log")
    func liveAnswerWins() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3700)
        bench.on(.quota(.codex, .exhausted(.weekly, resetsAt: Bench.start + 90000)))
        #expect(bench.phase(.turn("t1")) == .remindOnly)

        // The log only knows the five-hour limit, and tells it again after a rename.
        var renamed = QuotaStop.sample()
        renamed.title = "New name"
        bench.on(.stopped(renamed))
        let stop = bench.engine.record(.turn("t1"))?.stop
        #expect(bench.phase(.turn("t1")) == .remindOnly)
        #expect(stop?.title == "New name")
        #expect(stop?.window == .weekly)
        #expect(stop?.resetsAt == Bench.start + 90000)
    }

    @Test("A reported reset time replaces a worked out one, not the other way round")
    func estimates() {
        var bench = Bench()
        var estimate = QuotaStop.sample(resetsIn: 5 * 3600)
        estimate.resetIsEstimate = true
        bench.on(.stopped(estimate))
        bench.on(.stopped(.sample(resetsIn: 3600)))
        #expect(bench.engine.record(.turn("t1"))?.due == Bench.start + 3660)
        bench.on(.stopped(estimate))
        #expect(bench.engine.record(.turn("t1"))?.due == Bench.start + 3660)
        #expect(bench.engine.record(.turn("t1"))?.stop.resetIsEstimate == false)
    }

    @Test("The same turn in another conversation is a copy and changes nothing")
    func copyOfAStop() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        let effects = bench.on(.stopped(.sample(in: "c2")))
        #expect(effects.isEmpty)
        #expect(bench.engine.state.records.map(\.stop.conversation) == ["c1"])
    }

    @Test("6.4: each kind of notification can be switched off by itself")
    func switches() {
        func notices(_ change: (inout Settings) -> Void) -> [Notice.Kind] {
            var bench = Bench(change)
            bench.on(.stopped(.sample()))
            bench.on(.stopped(.sample("t2", in: "c2", window: .weekly)))
            bench.wait(3661)
            bench.on(.quota(.codex, .available))
            bench.on(.movedOn(t1, .no))
            bench.on(.sent(t1, .unclear("cut short")))
            bench.wait(30)
            bench.on(.looked(t1, .missing))
            return bench.log.compactMap { if case .notify(let notice) = $0 { notice.kind } else { nil } }
        }
        #expect(notices { _ in } == [.waiting, .onlyReminding(.weekly), .needsAttention(.unclear)])
        #expect(notices { $0.notifiesWaiting = false } == [.needsAttention(.unclear)])
        #expect(notices { $0.notifiesAttention = false } == [.waiting, .onlyReminding(.weekly)])
        #expect(notices { $0.notifiesContinued = false }.count == 3)
    }

    @Test("Stops from before setup are listed without a notification")
    func beforeSetup() {
        var bench = Bench { $0.setUpAt = Bench.start + 10 }
        #expect(bench.on(.stopped(.sample())).isEmpty)
        #expect(bench.reason(.turn("t1")) == .stoppedBeforeSetup)
    }

    @Test("Access that turns out unreadable while the quota is being asked stops the send", arguments: [false, true])
    func accessLearnedLate(isChecking: Bool) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        if isChecking { bench.on(.quota(.codex, .available)) }
        bench.on(.stopped(.sample(access: .unreadable)))
        if !isChecking { bench.on(.quota(.codex, .available)) }
        bench.on(.movedOn(.turn("t1"), .no))
        bench.wait(600)
        #expect(bench.sends(.turn("t1")) == 0)
        #expect(bench.phase(.turn("t1")) == .remindOnly)
        #expect(bench.reason(.turn("t1")) == .accessUnreadable)
    }

    @Test("7.1: skipping covers only this one stop")
    func skipOnce() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.on(.skip(t1))
        bench.wait(7200)
        #expect(bench.sends(t1) == 0)
        bench.on(.stopped(.sample("t2", at: bench.now)))
        #expect(bench.phase(t2) == .waiting)
    }

    @Test("7.4: continue now says how long it still takes")
    func continueNowTooEarly() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(60)
        #expect(bench.on(.continueNow(t1)) == [.askQuota(.codex)])
        let resets = Bench.start + 3600
        let effects = bench.on(.quota(.codex, .exhausted(.fiveHour, resetsAt: resets)))
        #expect(effects == [.notify(Notice(.stillExhausted, .sample()))])
        #expect(bench.engine.record(t1)?.due == resets + 60)
    }

    @Test("7.6: a reminder can be turned into a wait")
    func remindThenWait() {
        var bench = Bench()
        bench.on(.stopped(.sample(access: .full)))
        #expect(bench.phase(t1) == .remindOnly)
        bench.on(.continueAfterReset(t1))
        #expect(bench.phase(t1) == .waiting)
        bench.reachSending(t1)
        #expect(bench.sends(t1) == 1)
    }

    @Test("After an unclear send, continue now looks before sending again")
    func continueNowAfterUnclear() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: "q1")))
        bench.wait(100)
        #expect(bench.reason(t1) == .queuedNotStarted)
        #expect(bench.on(.continueNow(t1)) == [.look(t1, conversation: "c1")])
        bench.on(.looked(t1, .found(item: "q1")))
        #expect(bench.phase(t1) == .queued)
        #expect(bench.sends(t1) == 1)
    }

    @Test("E11: what is taken back is the new message, not the one before it")
    func forgetsOldItem() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: "q1")))
        bench.wait(100)
        bench.on(.continueNow(t1))
        // The user has deleted the first one.
        #expect(bench.on(.looked(t1, .missing)) == [.askQuota(.codex)])
        bench.on(.quota(.codex, .available))
        #expect(bench.on(.movedOn(t1, .no)) == [.send(t1, conversation: "c1")])
        bench.on(.sent(t1, .unclear("cut short")))
        bench.wait(30)
        for _ in 1...3 {
            bench.on(.looked(t1, .unreadable("x")))
            bench.wait(60)
        }
        #expect(bench.reason(t1) == .unclear)
        #expect(bench.on(.turn("t2", at: bench.now, by: .user)) == [.withdraw(t1, conversation: "c1", item: nil)])
    }

    @Test("Nothing goes out while paused, not even on request")
    func pausedMeansPaused() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.on(.setPaused(true))
        bench.on(.continueNow(t1))
        bench.wait(7200)
        #expect(bench.sends(t1) == 0)
        #expect(!bench.log.contains(.askQuota(.codex)))
    }

    @Test("Changing the full access choice applies to those already listed")
    func settingsApplyAtOnce() {
        var bench = Bench()
        bench.on(.stopped(.sample(access: .full)))
        var settings = bench.engine.settings
        settings.fullAccess = .continueToo
        bench.on(.changeSettings(settings))
        #expect(bench.phase(t1) == .waiting)
        settings.fullAccess = .remindOnly
        bench.on(.changeSettings(settings))
        #expect(bench.phase(t1) == .remindOnly)
        #expect(bench.reason(t1) == .fullAccess)
    }
}

@Suite struct HeldBack {
    private static let obstacles: [(surroundings: Surroundings, block: Block?)] = [
        (Surroundings(isOnline: false), nil),
        (Surroundings(isOnPower: false, isLidClosed: true), nil),
        (Surroundings(), .otherTool("Other")),
        (Surroundings(), .incompatible),
    ]

    private func meet(_ index: Int, _ bench: inout Bench) {
        bench.engine.surroundings = Self.obstacles[index].surroundings
        bench.on(.blocked(.codex, Self.obstacles[index].block))
    }

    @Test("E16: held back, then the quota is asked first", arguments: 0..<4)
    func holds(index: Int) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        meet(index, &bench)
        #expect(bench.wait(7200) == [])
        #expect(bench.engine.nextDue() == nil)
        bench.engine.surroundings = Surroundings()
        #expect(bench.on(.blocked(.codex, nil)) == [.askQuota(.codex)])
    }

    @Test("E16: a hold that appears after asking still stops the send", arguments: 0..<4)
    func lateHold(index: Int) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .available))
        meet(index, &bench)
        #expect(bench.on(.movedOn(t1, .no)) == [])
        #expect(bench.sends(t1) == 0)
        #expect(bench.phase(t1) == .waiting)
    }

    @Test("E16: a hold that appears right before the command runs stops the send, and is no failure", arguments: 0..<4)
    func lastMoment(index: Int) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        let number = bench.numbers[t1]!
        #expect(bench.engine.isWanted(number))
        meet(index, &bench)
        #expect(!bench.engine.isWanted(number))
        #expect(bench.on(.sent(t1, .notStarted("no longer wanted"))) == [])
        #expect(bench.phase(t1) == .waiting)
        #expect(bench.engine.record(t1)?.attempts == 0)
        #expect(bench.engine.nextDue() == nil)
        bench.engine.surroundings = Surroundings()
        #expect(bench.on(.blocked(.codex, nil)) == [.askQuota(.codex)])
    }

    @Test("E16: a queued message is not woken up in vain, and both attempts are kept for later", arguments: 0..<4)
    func wakesLater(index: Int) {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.reachSending(t1)
        bench.on(.sent(t1, .queued(item: "q1")))
        meet(index, &bench)
        #expect(bench.engine.nextDue() == nil)
        #expect(bench.wait(3600) == [])
        bench.engine.surroundings = Surroundings()
        #expect(bench.on(.blocked(.codex, nil)) == [.wake(t1, conversation: "c1", quietly: true)])
        #expect(bench.wait(40) == [.wake(t1, conversation: "c1", quietly: false)])
        bench.wait(5)
        bench.continues(t1, with: "t2")
        #expect(bench.outcome(t1) == .continued)
    }

    @Test("A closed lid on power is fine")
    func closedLidOnPower() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.on(Surroundings(isLidClosed: true))
        #expect(bench.wait(3660) == [.askQuota(.codex)])
    }

    @Test("E15: more than a day late is only reported")
    func tooLate() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.on(Surroundings(isOnline: false))
        bench.now += 3600 + 24 * 3600 + 1
        let effects = bench.on(Surroundings())
        #expect(effects == [.notify(Notice(.tooLate, .sample()))])
        #expect(bench.outcome(t1) == .tooLate)
    }

    @Test("E15: old stops found on launch are ignored")
    func ignoresOldStops() {
        var bench = Bench()
        #expect(bench.on(.stopped(.sample(at: Bench.start - 40 * 3600))) == [])
        #expect(bench.engine.state.records.isEmpty)
    }
}

@Suite struct StayingAwake {
    /// Up to the turn that our message has started.
    private func continued() -> Bench {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .available))
        bench.on(.movedOn(t1, .no))
        bench.on(.sent(t1, .queued(item: "q1")))
        bench.on(.turn("t2", at: bench.now + 5))
        bench.on(.looked(t1, .missing))
        return bench
    }

    @Test("9.4: awake while something waits, but not when nothing will come of it")
    func waiting() {
        var bench = Bench()
        #expect(!bench.engine.needsAwake)
        bench.on(.stopped(.sample("w1", in: "w", window: .weekly)))
        #expect(!bench.engine.needsAwake)
        bench.on(.stopped(.sample()))
        #expect(bench.engine.needsAwake)
        bench.on(.blocked(.codex, .otherTool("Other")))
        #expect(!bench.engine.needsAwake)
        bench.on(.blocked(.codex, nil))
        bench.on(.setPaused(true))
        #expect(!bench.engine.needsAwake)
        bench.on(.setPaused(false))
        // The network may come back at any moment.
        bench.on(Surroundings(isOnline: false))
        #expect(bench.engine.needsAwake)
        bench.on(.skip(t1))
        #expect(!bench.engine.needsAwake)
    }

    @Test("9.4: awake until the continued turn is over")
    func working() {
        var bench = continued()
        #expect(bench.outcome(t1) == .continued)
        #expect(bench.engine.needsAwake)
        bench.on(.turnEnded(.codex, conversation: "c1", turn: "other"))
        #expect(bench.engine.needsAwake)
        bench.on(.turnEnded(.codex, conversation: "c1", turn: "t2"))
        #expect(!bench.engine.needsAwake)
        #expect(bench.engine.nextDue() == nil)
    }

    @Test("9.4: not for the continued turn either while paused, blocked or left to another tool")
    func workingButHeld() {
        var bench = continued()
        bench.on(.setPaused(true))
        #expect(!bench.engine.needsAwake)
        bench.on(.setPaused(false))
        #expect(bench.engine.needsAwake)
        bench.on(.blocked(.codex, .otherTool("Other")))
        #expect(!bench.engine.needsAwake)
        bench.on(.blocked(.codex, nil))
        #expect(bench.engine.needsAwake)
        var settings = bench.engine.settings
        settings.unmanaged = [.codex]
        bench.on(.changeSettings(settings))
        #expect(!bench.engine.needsAwake)
    }

    @Test("9.4: the turn is over before anybody knows that it was ours")
    func overAlready() {
        var bench = Bench()
        bench.on(.stopped(.sample()))
        bench.wait(3660)
        bench.on(.quota(.codex, .available))
        bench.on(.movedOn(t1, .no))
        bench.on(.sent(t1, .queued(item: "q1")))
        bench.on(.turn("t2", at: bench.now + 5))
        bench.on(.turnEnded(.codex, conversation: "c1", turn: "t2"))
        #expect(bench.engine.needsAwake)
        bench.on(.looked(t1, .missing))
        #expect(bench.outcome(t1) == .continued)
        #expect(!bench.engine.needsAwake)
    }

    @Test("9.4: the next turn of the user is their own business")
    func nextTurn() {
        var bench = continued()
        bench.on(.turn("t3", at: bench.now + 600, by: .user))
        #expect(!bench.engine.needsAwake)
    }

    @Test("9.4: a turn that never ends does not keep the Mac awake for ever")
    func neverEnds() {
        var bench = continued()
        bench.wait(5 * 3600)
        #expect(bench.engine.needsAwake)
        bench.wait(3600 + 10)
        #expect(!bench.engine.needsAwake)
        #expect(bench.engine.nextDue() == nil)
    }
}

@Suite("10.1: while the connection test has a conversation") struct NextToATest {
    @Test("A stop there waits until the test is over, others do not")
    func waits() {
        var bench = Bench()
        bench.on(.test(.codex, conversation: "c1", .begins))
        bench.on(.test(.codex, conversation: "c1", .sends))
        bench.on(.stopped(.sample()))
        #expect(bench.phase(t1) == .waiting)
        // No timer either: there is nothing to do before the test is over.
        #expect(bench.engine.nextDue() == nil)
        bench.wait(3 * 3600)
        #expect(!bench.log.contains(.askQuota(.codex)))

        let t2 = StopID.turn("t2")
        bench.on(.stopped(.sample("t2", in: "c2", at: bench.now)))
        bench.reachSending(t2)
        #expect(bench.sends(t2) == 1)
        bench.on(.sent(t2, .queued(item: "q2")))
        #expect(bench.phase(t1) == .waiting)

        bench.on(.test(.codex, conversation: "c1", .isGone))
        #expect(bench.on(.test(.codex, conversation: "c1", .ends)) == [.askQuota(.codex)])
        bench.on(.quota(.codex, .available))
        bench.on(.movedOn(t1, .no))
        #expect(bench.sends(t1) == 1)
    }

    @Test("Its message counts as going on by hand")
    func movesOn() {
        var bench = Bench()
        bench.on(.test(.codex, conversation: "c1", .begins))
        bench.on(.stopped(.sample()))
        bench.on(.turn("t2", at: bench.now + 5))
        #expect(bench.outcome(t1) == .continuedByUser)
        bench.on(.test(.codex, conversation: "c1", .ends))
        bench.wait(2 * 3600)
        #expect(bench.sends(t1) == 0)
    }

    @Test("The app goes down during a test: its message may still turn up for a while")
    func crash() {
        var bench = Bench()
        bench.on(.stopped(.sample(resetsIn: -120)))
        bench.on(.setPaused(true))
        bench.on(.test(.codex, conversation: "c1", .sends))
        let sentAt = bench.now
        bench.engine = Engine(state: bench.engine.state, settings: bench.engine.settings)
        bench.on(.launched)
        bench.on(.caughtUp(.codex))
        bench.now += 30
        #expect(bench.on(.setPaused(false)) == [])
        #expect(bench.engine.nextDue() == sentAt + 180)
        #expect(bench.wait(150) == [.askQuota(.codex)])
        #expect(bench.engine.state.tests == ["c1": TestMessage(agent: .codex, sentAt: sentAt)])
        bench.on(.test(.codex, conversation: "c1", .isGone))
        #expect(bench.engine.state.tests.isEmpty)
    }

    @Test("What nobody could take back is forgotten some day, like everything else")
    func forgets() {
        var bench = Bench()
        bench.on(.test(.codex, conversation: "c1", .sends))
        bench.wait(29 * 86400)
        #expect(bench.engine.state.tests.count == 1)
        bench.wait(2 * 86400)
        #expect(bench.engine.state.tests.isEmpty)
    }

    @Test("Only a conversation that is not in the list is free for it")
    func isFree() {
        var bench = Bench()
        #expect(bench.engine.state.isFree("c1", of: .codex))
        bench.on(.stopped(.sample()))
        #expect(!bench.engine.state.isFree("c1", of: .codex))
        #expect(bench.engine.state.isFree("c1", of: .antigravity))
        #expect(bench.engine.state.isFree("c2", of: .codex))
        bench.on(.skip(t1))
        #expect(bench.engine.state.isFree("c1", of: .codex))
    }
}

@Suite struct RuleTable {
    private func verdict(
        _ stop: QuotaStop = .sample(), chain: Chain? = nil, _ change: (inout Settings) -> Void = { _ in }
    ) -> Verdict {
        var settings = Settings()
        settings.setUpAt = Bench.start - 60
        change(&settings)
        return Rules.verdict(for: stop, chain: chain, settings: settings)
    }

    @Test("E13: every row of the table")
    func rows() {
        #expect(verdict { $0.unmanaged = [.codex] } == .ignore)
        #expect(verdict(.sample(at: Bench.start - 61)) == .remind(.stoppedBeforeSetup))
        #expect(verdict { $0.setUpAt = nil } == .remind(.stoppedBeforeSetup))
        #expect(verdict(.sample(originIsKnown: false)) == .remind(.unknownOrigin))
        #expect(verdict(.sample(window: .weekly)) == .remind(.weekly))
        #expect(verdict(.sample(window: .weekly)) { $0.continuesAfterWeekly = true } == .proceed)
        #expect(verdict(.sample(access: .full)) == .remind(.fullAccess))
        #expect(verdict(.sample(access: .full)) { $0.fullAccess = .remindOnly } == .remind(.fullAccess))
        #expect(verdict(.sample(access: .full)) { $0.fullAccess = .continueToo } == .proceed)
        let busy = Chain(startedTurn: "t1", continuedAt: Bench.start - 3600, inARow: 10)
        #expect(verdict(chain: busy) == .remind(.tooManyInARow))
        #expect(verdict(chain: busy) { $0.maxInARow = 11 } == .proceed)
        #expect(verdict(.sample("t2"), chain: busy) == .proceed)
        let refused = Chain(startedTurn: "t1", continuedAt: Bench.start - 10, inARow: 3, turnedAway: 2)
        #expect(verdict(chain: refused) == .attention(.turnedAway))
        #expect(verdict(.sample(at: Bench.start + 600), chain: refused) == .proceed)
        #expect(verdict() == .proceed)
    }

    @Test("E13: an unreadable permission is never covered by the full access choice")
    func unreadableAccess() {
        #expect(verdict(.sample(access: .unreadable)) { $0.fullAccess = .continueToo } == .remind(.accessUnreadable))
    }

    @Test("E13: the rules are asked again right before sending")
    func askedAgain() {
        var bench = Bench { $0.fullAccess = .continueToo }
        bench.on(.stopped(.sample(access: .full)))
        bench.wait(3660)
        bench.on(.quota(.codex, .available))
        var settings = bench.engine.settings
        settings.fullAccess = .remindOnly
        bench.on(.changeSettings(settings))
        let effects = bench.on(.movedOn(t1, .no))
        #expect(bench.sends(t1) == 0)
        #expect(bench.phase(t1) == .remindOnly)
        #expect(effects == [.notify(Notice(.onlyReminding(.fullAccess), .sample(access: .full)))])
    }
}

@Suite struct InARow {
    /// Continues the conversation `count` times; each new turn runs `running` seconds before it stops.
    private func run(_ count: Int, running: TimeInterval) -> (Bench, StopID) {
        var bench = Bench()
        var id = StopID.turn("r0")
        bench.on(.stopped(.sample("r0")))
        for round in 1...count {
            guard bench.phase(id) == .waiting else { break }
            bench.reachSending(id)
            bench.on(.sent(id, .queued(item: nil)))
            bench.continues(id, with: "r\(round)")
            bench.wait(running)
            id = .turn("r\(round)")
            bench.on(.stopped(.sample("r\(round)", at: bench.now)))
        }
        return (bench, id)
    }

    @Test("E14: ten in a row, then only a reminder")
    func ten() {
        let (bench, last) = run(12, running: 1800)
        #expect(last == .turn("r10"))
        #expect(bench.reason(last) == .tooManyInARow)
    }

    @Test("E14: a word from the user starts the count again")
    func userResets() {
        var (bench, _) = run(9, running: 1800)
        #expect(bench.engine.state.chains["c1"]?.inARow == 9)
        bench.on(.turn("mine", at: bench.now + 1, by: .user))
        bench.wait(600)
        bench.on(.stopped(.sample("mine", at: bench.now)))
        #expect(bench.phase(.turn("mine")) == .waiting)
        bench.reachSending(.turn("mine"))
        bench.on(.sent(.turn("mine"), .queued(item: nil)))
        bench.continues(.turn("mine"), with: "next")
        #expect(bench.engine.state.chains["c1"]?.inARow == 1)
    }

    @Test("E14: turned away three times in a row")
    func turnedAway() {
        let (bench, last) = run(5, running: 10)
        #expect(last == .turn("r3"))
        #expect(bench.phase(last) == .attention)
        #expect(bench.reason(last) == .turnedAway)
    }

    @Test("E14: also when each stop is told before its turn, so that nobody knows who started it")
    func turnedAwayUnseen() {
        var bench = Bench()
        var id = StopID.turn("r0")
        bench.on(.stopped(.sample("r0")))
        for round in 1...3 {
            bench.reachSending(id)
            bench.on(.sent(id, .queued(item: "q\(round)")))
            bench.wait(10)
            bench.on(.stopped(.sample("r\(round)", at: bench.now)))
            bench.on(.withdrawn(id, .gone))
            #expect(bench.outcome(id) == .continued)
            id = .turn("r\(round)")
            #expect(bench.phase(id) == .waiting)
        }
        #expect(bench.engine.state.chains["c1"]?.inARow == 3)
        bench.reachSending(id)
        #expect(bench.sends(id) == 0)
        #expect(bench.reason(id) == .turnedAway)
        #expect(bench.notices.last == .needsAttention(.turnedAway))
    }
}
