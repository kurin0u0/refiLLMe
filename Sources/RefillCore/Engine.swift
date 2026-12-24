import Foundation

/// Something that happened.
public enum Event: Equatable, Sendable {
    // From an agent.
    case stopped(QuotaStop)
    case turnStarted(Agent, conversation: String, NewTurn)
    /// However it ended.
    case turnEnded(Agent, conversation: String, turn: String)
    /// To the question with this number.
    case answer(Int, Answer)

    // From the user.
    case skip(StopID)
    case continueAfterReset(StopID)
    case continueNow(StopID)
    case setPaused(Bool)
    case changeSettings(Settings)
    /// True takes back what is still queued: quit once `Engine.isSettled`. False when the user stays after all.
    case setQuitting(Bool)
    /// The connection test uses this conversation. Only where `State.isFree`.
    case test(Agent, conversation: String, TestStep)

    // From the Mac.
    case launched
    /// Everything that happened to this agent before the launch has been told.
    case caughtUp(Agent)
    /// What keeps anything from being sent to this agent. Nil when all is well.
    case blocked(Agent, Block?)
    case tick
}

/// What the connection test does in a conversation.
public enum TestStep: Equatable, Sendable {
    /// Nothing is continued there from now on.
    case begins
    /// Its message goes out now.
    case sends
    /// Its message is not in the queue any more, whatever has become of it.
    case isGone
    case ends
}

/// Something to do. Only after the state is on disk.
public enum Effect: Equatable, Sendable {
    case ask(Question)
    /// `quietly` keeps the agent's window in the background.
    case wake(StopID, conversation: String, quietly: Bool)
    case notify(Notice)
}

/// Something an agent has to answer.
public struct Question: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case quota
        /// Whether the conversation has a new turn.
        case movedOn(since: Date)
        case send
        /// Whether a message of ours is in the queue.
        case look
        case withdraw(item: String?)
    }

    /// Goes back with the answer. After a pause the same question is asked again,
    /// and the answer to the first one must not count for the second.
    public var number: Int
    public var stop: StopID
    public var conversation: String
    public var kind: Kind
}

public enum Answer: Equatable, Sendable {
    case quota(QuotaAnswer)
    case movedOn(MovedOnAnswer)
    case sent(SendResult)
    case looked(QueueAnswer)
    case withdrawn(WithdrawResult)
}

/// Something the user should hear about.
public struct Notice: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case waiting
        case onlyReminding(Reason)
        case continued
        case needsAttention(Reason)
        case tooLate
        /// Answer to "continue now" while the quota is still used up.
        case stillExhausted
    }

    public var kind: Kind
    public var stop: QuotaStop

    public init(_ kind: Kind, _ stop: QuotaStop) {
        self.kind = kind
        self.stop = stop
    }
}

/// What the Mac is doing. Not saved.
public struct Surroundings: Equatable, Sendable {
    /// Awake as well. A Mac that sleeps wakes up now and then with a dark screen, for moments too short for any work.
    public var isOnline = true
    public var isOnPower = true
    public var isLidClosed = false

    public init(isOnline: Bool = true, isOnPower: Bool = true, isLidClosed: Bool = false) {
        self.isOnline = isOnline
        self.isOnPower = isOnPower
        self.isLidClosed = isLidClosed
    }
}

/// Why an agent must not be sent anything right now. Not saved.
public enum Block: Equatable, Sendable {
    /// Another tool also continues conversations and the user has not chosen yet.
    case otherTool(String)
    case missing
    case tooOld
    /// It is there, but works in a way we do not understand.
    case incompatible
    /// Nobody can tell whether another tool continues conversations as well.
    case unchecked
}

/// Why nothing is sent although the time has come.
public enum Hold: Equatable, Sendable {
    case paused
    case blocked(Block)
    case offline
    case lidClosed
}

/// Decides. It gets every event together with the time and answers with what to do;
/// it never touches a file, a process or the clock itself.
public struct Engine: Sendable {
    public private(set) var state: State
    public private(set) var settings: Settings
    /// To be set before every event. By itself it does nothing; the event decides what to make of it.
    public var surroundings: Surroundings {
        didSet {
            guard !surroundings.isOnline else { return }
            // Reading the queue does not need the network, so when that fails, it counts all the same.
            for index in state.records.indices where ![.verifying, .looking].contains(state.records[index].phase) {
                state.records[index].failedAsks = 0
            }
        }
    }
    public private(set) var blocks: [Agent: Block]
    /// Records whose "continue now" is still waiting for an answer.
    private var impatient: Set<StopID> = []
    /// The one question about each record whose answer still counts.
    private var open: [StopID: Int] = [:]
    private var lastNumber = 0
    /// Agents that have not told yet what happened while the app was not running.
    private var catchingUp: Set<Agent> = []
    /// The last turn that ended, by conversation. We may only learn later that it was ours.
    private var endedTurns: [String: String] = [:]
    /// Conversations the connection test is busy with. Nothing is continued there meanwhile.
    private var underTest: Set<String> = []
    public private(set) var isQuitting = false
    private let timing: Timing

    public init(
        state: State = State(), settings: Settings = Settings(), surroundings: Surroundings = Surroundings(),
        blocks: [Agent: Block] = [:], timing: Timing = Timing()
    ) {
        self.state = state
        self.settings = settings
        self.surroundings = surroundings
        self.blocks = blocks
        self.timing = timing
    }

    public mutating func handle(_ event: Event, now: Date) -> [Effect] {
        var effects: [Effect] = []
        switch event {
        case .stopped(let stop):
            stopped(stop, now, &effects)
        case .turnStarted(let agent, let conversation, let turn):
            turnStarted(agent, conversation, turn, now, &effects)
        case .turnEnded(_, let conversation, let turn):
            endedTurns[conversation] = turn
            if state.chains[conversation]?.startedTurn == turn { state.chains[conversation]?.isRunning = false }
        case .answer(let number, let answer):
            answered(number, answer, now, &effects)
        case .skip(let id):
            skip(id, now, &effects)
        case .continueAfterReset(let id):
            continueAfterReset(id, now)
        case .continueNow(let id):
            continueNow(id, now)
        case .setPaused(let isPaused):
            state.isPaused = isPaused
            if isPaused { holdEverything(now, &effects) }
        case .setQuitting(let isQuitting):
            self.isQuitting = isQuitting
            if isQuitting { holdEverything(now, &effects) }
        case .test(let agent, let conversation, let step):
            switch step {
            case .begins: underTest.insert(conversation)
            case .sends: state.tests[conversation] = TestMessage(agent: agent, sentAt: now)
            case .isGone: state.tests[conversation] = nil
            case .ends: underTest.remove(conversation)
            }
        case .changeSettings(let new):
            settings = new
            applyRulesAgain(now, &effects)
        case .launched:
            launched(now, &effects)
        case .caughtUp(let agent):
            catchingUp.remove(agent)
        case .blocked(let agent, let block):
            blocks[agent] = block
        case .tick:
            break
        }
        advance(now, &effects)
        forgetOldRecords(now)
        return effects
    }

    // MARK: - Questions about the state

    /// When `tick` is next needed. A record that is held back, or whose turn has not come because
    /// of another one, waits for an event instead.
    public func nextDue() -> Date? {
        let busy = Set(state.records.lazy.filter(\.phase.isBusy).map(\.id.agent))
        let due = state.records.compactMap { record -> Date? in
            guard !hasToWait(record) else { return nil }
            guard record.phase == .waiting else { return record.due }
            let agent = record.id.agent
            let isHeldBack = catchingUp.contains(agent) || busy.contains(agent) || hold(for: agent) != nil || isBehindAnother(record)
            return isHeldBack ? nil : readyAt(record)
        }
        return (due + state.chains.values.filter(\.isRunning).map { $0.continuedAt + timing.maxRunning }).min()
    }

    public func hold(for agent: Agent) -> Hold? {
        state.isPaused || isQuitting ? .paused : obstacle(for: agent)
    }

    /// What also keeps a message back that the user sends by hand during a pause.
    public func obstacle(for agent: Agent) -> Hold? {
        if let block = blocks[agent] { return .blocked(block) }
        if !surroundings.isOnline { return .offline }
        if surroundings.isLidClosed, !surroundings.isOnPower { return .lidClosed }
        return nil
    }

    /// The Mac should not fall asleep: a conversation waits for its turn, or works now that it has been continued.
    public var needsAwake: Bool {
        state.records.contains { record in
            let isAtWork = record.outcome == .continued && state.chains[record.stop.conversation]?.isRunning == true
            guard isAtWork || record.isUnderWay, !settings.unmanaged.contains(record.id.agent) else { return false }
            return switch hold(for: record.id.agent) {
            case .paused, .blocked: false
            case .offline, .lidClosed, nil: true
            }
        }
    }

    /// Whether this question still has to be answered: nobody has changed their mind since, and nothing has come in between.
    public func isWanted(_ number: Int) -> Bool {
        guard let id = open.first(where: { $0.value == number })?.key, let record = record(id) else { return false }
        return !record.isUnwanted && hold(for: id.agent) == nil
    }

    /// Nothing is on its way any more, so quitting cannot leave a message behind unnoticed.
    public var isSettled: Bool {
        !state.records.contains { record in
            switch record.phase {
            case .sending, .verifying, .looking, .withdrawing: true
            default: false
            }
        }
    }

    /// Until then a message of a test that is not in the queue can still turn up there. Nil without such a message.
    public func testSettles(in conversation: String) -> Date? {
        state.tests[conversation].map { $0.sentAt + timing.answerLimit }
    }

    public func record(_ id: StopID) -> Record? {
        state.records.first { $0.id == id }
    }

    // MARK: - From an agent

    private mutating func stopped(_ stop: QuotaStop, _ now: Date, _ effects: inout [Effect]) {
        if let index = index(of: stop.id) {
            update(index, with: stop, now, &effects)
            return
        }
        guard now <= latest(for: stop) else { return }

        // The conversation stopped again, so whatever came before is over. Who started the turn is not known here.
        let earlier = activeIndices(stop.id.agent, stop.conversation)
        guard earlier.allSatisfy({ state.records[$0].stop.stoppedAt <= stop.stoppedAt }) else { return }
        let turn = NewTurn(id: stop.id.turn, startedAt: stop.stoppedAt, starter: .unknown)
        for index in earlier { supersede(index, by: turn, now, &effects) }

        var record = Record(stop: stop, phase: .waiting, since: now)
        switch verdict(for: stop) {
        case .ignore:
            return
        case .proceed:
            record.due = afterReset(stop)
            notify(.waiting, stop, &effects)
        case .remind(let reason):
            record.phase = .remindOnly
            record.reason = reason
            record.due = latest(for: stop)
            // Those from before setup are in the list, but they are no news.
            if reason != .stoppedBeforeSetup { notify(.onlyReminding(reason), stop, &effects) }
        case .attention(let reason):
            record.phase = .attention
            record.reason = reason
            notify(.needsAttention(reason), stop, &effects)
        }
        state.records.append(record)
        state.records.sort { ($0.stop.stoppedAt, $0.id.turn) < ($1.stop.stoppedAt, $1.id.turn) }
    }

    /// The same stop seen again: a subtask reported it first, or the title or access became known.
    private mutating func update(_ index: Int, with stop: QuotaStop, _ now: Date, _ effects: inout [Effect]) {
        // Up to the moment of sending. What is learned while the quota is being asked counts as well.
        guard [.waiting, .askingQuota, .checking, .remindOnly].contains(state.records[index].phase) else { return }
        let old = state.records[index].stop
        guard old != stop, old.conversation == stop.conversation else { return }
        var merged = stop
        merged.stoppedAt = min(old.stoppedAt, stop.stoppedAt)
        // Codex may have told us more since the stop than the log knows. The later reset is the one that counts,
        // together with the limit it belongs to. A worked out time never replaces a reported one.
        let isOldBetter = old.resetIsEstimate == stop.resetIsEstimate ? old.resetsAt >= stop.resetsAt : stop.resetIsEstimate
        if isOldBetter {
            merged.window = old.window
            merged.resetsAt = old.resetsAt
            merged.resetIsEstimate = old.resetIsEstimate
        }
        state.records[index].stop = merged
        if state.records[index].phase == .waiting, merged.resetsAt != old.resetsAt {
            state.records[index].due = afterReset(merged)
        }
        reconsider(index, now, &effects)
    }

    private mutating func turnStarted(
        _ agent: Agent, _ conversation: String, _ turn: NewTurn, _ now: Date, _ effects: inout [Effect]
    ) {
        if let chain = state.chains[conversation], chain.startedTurn != turn.id, turn.startedAt >= chain.continuedAt {
            state.chains[conversation]?.isRunning = false
        }
        for index in activeIndices(agent, conversation) {
            let stop = state.records[index].stop
            guard turn.id != stop.id.turn, turn.startedAt >= stop.stoppedAt.addingTimeInterval(-1) else { continue }
            supersede(index, by: turn, now, &effects)
        }
    }

    /// The conversation has a newer turn than the one that stopped.
    private mutating func supersede(_ index: Int, by turn: NewTurn, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        guard record.mayHaveMessageOut else { return finish(index, .continuedByUser, now) }

        // If our message has left the queue, it was the one that started this turn.
        // If not, it has to come back, or it would run after the user's.
        let isNews = switch record.newTurn {
        case nil: true
        case let known? where known.id == turn.id: known.starter == .unknown
        case let known?: known.startedAt <= turn.startedAt
        }
        if isNews { state.records[index].newTurn = turn }
        takeBackSoon(index, now, &effects)
    }

    /// Our message has become this turn.
    private mutating func continued(_ index: Int, by turn: NewTurn, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        let earlier = state.chains[record.stop.conversation]
        state.chains[record.stop.conversation] = Chain(turn, continuing: record.stop, after: earlier, timing: timing)
        state.chains[record.stop.conversation]?.isRunning = endedTurns[record.stop.conversation] != turn.id
        finish(index, .continued, now)
        if record.cancellation != nil { state.records[index].reason = .tooLateToStop }
        notify(.continued, record.stop, &effects)
    }

    private mutating func answered(_ number: Int, _ answer: Answer, _ now: Date, _ effects: inout [Effect]) {
        guard let id = open.first(where: { $0.value == number })?.key, let index = index(of: id) else { return }
        switch (state.records[index].phase, answer) {
        case (.askingQuota, .quota(let answer)): quota(index, answer, now, &effects)
        case (.checking, .movedOn(let answer)): movedOn(index, answer, now, &effects)
        case (.sending, .sent(let result)): sent(index, result, now, &effects)
        case (.looking, .looked(let answer)): looked(index, answer, now, &effects)
        case (.withdrawing, .withdrawn(let result)): withdrawn(index, result, now, &effects)
        default: break
        }
    }

    private mutating func quota(_ index: Int, _ answer: QuotaAnswer, _ now: Date, _ effects: inout [Effect]) {
        switch answer {
        case .available:
            // Any trouble is only over once the other question has an answer as well.
            enter(.checking, index, now, due: now + timing.answerLimit)
            ask(.movedOn(since: state.records[index].stop.stoppedAt), index, &effects)
        case .exhausted(let window, let resetsAt):
            state.records[index].failedAsks = 0
            let becameWeekly = window == .weekly && state.records[index].stop.window != .weekly
            state.records[index].stop.window = window
            state.records[index].stop.resetsAt = resetsAt
            state.records[index].stop.resetIsEstimate = false
            if impatient.remove(state.records[index].id) != nil {
                effects.append(.notify(Notice(.stillExhausted, state.records[index].stop)))
            }
            // Approval was for a wait of hours, not of days.
            if becameWeekly { state.records[index].isApproved = false }
            enter(.waiting, index, now, due: max(resetsAt + timing.afterReset, now + timing.askAgain))
            reconsider(index, now, &effects)
            if state.records[index].phase == .remindOnly, let reason = state.records[index].reason {
                notify(.onlyReminding(reason), state.records[index].stop, &effects)
            }
        case .unreadable:
            couldNotAsk(index, .quotaUnreadable, now, &effects)
        }
    }

    private mutating func movedOn(_ index: Int, _ answer: MovedOnAnswer, _ now: Date, _ effects: inout [Effect]) {
        switch answer {
        case .yes(let turn):
            supersede(index, by: turn, now, &effects)
        case .unreadable:
            couldNotAsk(index, .conversationUnreadable, now, &effects)
        case .no:
            state.records[index].failedAsks = 0
            impatient.remove(state.records[index].id)
            guard hold(for: state.records[index].id.agent) == nil else {
                enter(.waiting, index, now, due: now)
                return
            }
            reconsider(index, now, &effects)
            guard state.records[index].phase == .checking else {
                if state.records[index].phase == .remindOnly, let reason = state.records[index].reason {
                    notify(.onlyReminding(reason), state.records[index].stop, &effects)
                }
                return
            }
            // What is known of an earlier message says nothing about this one.
            state.records[index].queueItem = nil
            enter(.sending, index, now, due: now + timing.answerLimit)
            ask(.send, index, &effects)
        }
    }

    private mutating func sent(_ index: Int, _ result: SendResult, _ now: Date, _ effects: inout [Effect]) {
        switch result {
        case .queued(let item):
            isQueued(index, item, now, &effects)
        case .notStarted:
            wasNotSent(index, now, &effects)
        case .failed:
            verify(index, mayRetry: true, now)
        case .unclear:
            verify(index, mayRetry: false, now)
        }
    }

    private mutating func looked(_ index: Int, _ answer: QueueAnswer, _ now: Date, _ effects: inout [Effect]) {
        // Looked early because the message is not wanted any more. It can still turn up.
        if let certainAt = state.records[index].certainAt, now < certainAt, answer.item == nil {
            enter(.verifying, index, now, due: certainAt)
            return
        }
        if case .unreadable = answer {} else { state.records[index].failedAsks = 0 }
        switch answer {
        case .found(let item):
            // Then another message started the turn. The user can queue some as well.
            state.records[index].newTurn?.starter = .user
            isQueued(index, item, now, &effects)
        case .missing:
            if let turn = state.records[index].turnMaybeOurs {
                continued(index, by: turn, now, &effects)
            } else if state.records[index].mayRetry {
                wasNotSent(index, now, &effects)
            } else {
                isUnclear(index, now, &effects)
            }
        case .unreadable:
            // Without a new turn, a moment later may do. With one from the queue, it was most likely our message that has started
            // it, but if it was one of the user's, ours is still behind it. In any other case the user should hear about it now.
            guard !state.records[index].isUnwanted || state.records[index].newTurn?.starter == .queue else {
                return isUnclear(index, now, &effects)
            }
            state.records[index].failedAsks += 1
            if state.records[index].failedAsks < Count.maxLooks {
                enter(.verifying, index, now, due: now + timing.askAgain)
            } else {
                isUnclear(index, now, &effects)
            }
        }
    }

    private mutating func withdrawn(_ index: Int, _ result: WithdrawResult, _ now: Date, _ effects: inout [Effect]) {
        switch result {
        case .withdrawn:
            state.records[index].queueItem = nil
            settle(index, now)
        case .gone:
            if let turn = state.records[index].turnMaybeOurs {
                continued(index, by: turn, now, &effects)
            } else if state.records[index].reason != .unclear {
                // Taken a moment ago. Its turn should show up any second; no more waking.
                state.records[index].wakes = 2
                enter(.queued, index, now, due: now + timing.afterWake)
            } else if state.records[index].cancellation == .hold, state.records[index].newTurn == nil {
                // It was never seen in the queue, and it is not there now.
                state.records[index].cancellation = nil
                enter(.attention, index, now, due: nil)
            } else {
                settle(index, now)
            }
        case .failed:
            mayStillRun(index, now, &effects)
        }
    }

    // MARK: - From the user

    private mutating func skip(_ id: StopID, _ now: Date, _ effects: inout [Effect]) {
        guard let index = index(of: id) else { return }
        impatient.remove(id)
        // One more attempt to take it back. When that fails too, it is only out of sight: until the message
        // is accounted for, no other one may go to this conversation.
        if state.records[index].phase == .attention, state.records[index].reason == .mayStillRun {
            state.records[index].isDismissed = true
        }
        cancel(index, as: .skipped, now, &effects)
    }

    private mutating func continueAfterReset(_ id: StopID, _ now: Date) {
        guard let index = index(of: id), state.records[index].phase == .remindOnly else { return }
        state.records[index].isApproved = true
        state.records[index].reason = nil
        enter(.waiting, index, now, due: max(afterReset(state.records[index].stop), now))
    }

    private mutating func continueNow(_ id: StopID, _ now: Date) {
        guard let index = index(of: id), !state.isPaused else { return }
        let record = state.records[index]
        switch (record.phase, record.reason) {
        case (.attention, .queuedNotStarted), (.attention, .mayStillRun), (.attention, .unclear):
            // It may still be in the queue. Look before sending another one.
            impatient.insert(id)
            state.records[index].mayRetry = true
            state.records[index].cancellation = nil
            state.records[index].newTurn = nil
            state.records[index].wakes = 0
            state.records[index].attempts = 0
            state.records[index].failedAsks = 0
            enter(.verifying, index, now, due: now)
        case (.waiting, _), (.remindOnly, _), (.attention, _):
            impatient.insert(id)
            state.records[index].attempts = 0
            state.records[index].failedAsks = 0
            enter(.waiting, index, now, due: now)
        default:
            return
        }
        state.records[index].isApproved = true
        state.records[index].reason = nil
    }

    private mutating func applyRulesAgain(_ now: Date, _ effects: inout [Effect]) {
        // Where a message may be out, the record stays, or the same stop could get another one later.
        state.records.removeAll { $0.isActive && !$0.mayHaveMessageOut && settings.unmanaged.contains($0.id.agent) }
        for index in state.records.indices {
            if state.records[index].phase == .waiting || state.records[index].phase == .remindOnly {
                reconsider(index, now, &effects)
            } else if state.records[index].isActive, settings.unmanaged.contains(state.records[index].id.agent) {
                cancel(index, as: .skipped, now, &effects)
            }
        }
    }

    private mutating func holdEverything(_ now: Date, _ effects: inout [Effect]) {
        impatient.removeAll()
        for index in state.records.indices where state.records[index].phase.isBusy || state.records[index].mayHaveMessageOut {
            cancel(index, as: .hold, now, &effects)
        }
    }

    // MARK: - From the Mac

    private mutating func launched(_ now: Date, _ effects: inout [Effect]) {
        isQuitting = false
        catchingUp = Set(Agent.allCases)
        for index in state.records.indices {
            switch state.records[index].phase {
            case .askingQuota, .checking:
                enter(.waiting, index, now, due: now)
            case .sending:
                // It was on its way when the app went down. Nobody knows, so never again.
                verify(index, mayRetry: false, now)
            case .looking:
                enter(.verifying, index, now, due: now)
            case .withdrawing:
                takeBack(index, now, &effects)
            case .waiting, .verifying, .queued, .remindOnly, .attention, .done:
                break
            }
        }
        // The settings may have been saved after the list for the last time.
        applyRulesAgain(now, &effects)
    }

    /// Does whatever has become due.
    private mutating func advance(_ now: Date, _ effects: inout [Effect]) {
        for index in state.records.indices {
            let record = state.records[index]
            guard let due = record.due, due <= now, !hasToWait(record) else { continue }
            switch record.phase {
            case .askingQuota:
                couldNotAsk(index, .quotaUnreadable, now, &effects)
            case .checking:
                couldNotAsk(index, .conversationUnreadable, now, &effects)
            case .sending:
                sent(index, .unclear("no answer"), now, &effects)
            case .verifying:
                look(index, now, &effects)
            case .looking:
                looked(index, .unreadable("no answer"), now, &effects)
            case .withdrawing:
                withdrawn(index, .failed("no answer"), now, &effects)
            case .queued:
                nudge(index, now, &effects)
            case .remindOnly:
                finish(index, .reminded, now)
            case .waiting, .attention, .done:
                break
            }
        }
        for agent in Agent.allCases { startNext(agent, now, &effects) }
        for (conversation, chain) in state.chains where chain.isRunning && now >= chain.continuedAt + timing.maxRunning {
            state.chains[conversation]?.isRunning = false
        }
    }

    /// Takes the next conversation whose time has come, earliest stop first, one at a time.
    private mutating func startNext(_ agent: Agent, _ now: Date, _ effects: inout [Effect]) {
        guard !catchingUp.contains(agent) else { return }
        for index in state.records.indices where state.records[index].id.agent == agent
            && state.records[index].phase == .waiting && now > latest(for: state.records[index].stop) {
            finish(index, .tooLate, now)
            notify(.tooLate, state.records[index].stop, &effects)
        }
        guard hold(for: agent) == nil,
              !state.records.contains(where: { $0.id.agent == agent && $0.phase.isBusy }),
              let index = state.records.firstIndex(where: { record in
                  guard record.id.agent == agent, record.phase == .waiting, let readyAt = readyAt(record) else { return false }
                  return readyAt <= now && !isBehindAnother(record)
              })
        else { return }
        enter(.askingQuota, index, now, due: now + timing.answerLimit)
        ask(.quota, index, &effects)
    }

    /// Queued, but no turn yet: open the conversation, first quietly, then the ordinary way.
    private mutating func nudge(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        guard record.wakes < 2 else {
            if record.newTurn != nil {
                // It ran before the turn we know of.
                settle(index, now)
            } else if record.cancellation != nil {
                mayStillRun(index, now, &effects)
            } else {
                needsAttention(index, .queuedNotStarted, now, &effects)
            }
            return
        }
        state.records[index].wakes += 1
        state.records[index].due = now + timing.afterWake
        effects.append(.wake(record.id, conversation: record.stop.conversation, quietly: record.wakes == 0))
    }

    // MARK: - Steps

    private mutating func enter(_ phase: Phase, _ index: Int, _ now: Date, due: Date?) {
        state.records[index].phase = phase
        state.records[index].since = now
        state.records[index].due = due
        open[state.records[index].id] = nil
    }

    private mutating func ask(_ kind: Question.Kind, _ index: Int, _ effects: inout [Effect]) {
        let stop = state.records[index].stop
        lastNumber += 1
        open[stop.id] = lastNumber
        effects.append(.ask(Question(number: lastNumber, stop: stop.id, conversation: stop.conversation, kind: kind)))
    }

    private mutating func finish(_ index: Int, _ outcome: Outcome, _ now: Date) {
        impatient.remove(state.records[index].id)
        enter(.done, index, now, due: nil)
        state.records[index].outcome = outcome
        state.records[index].reason = nil
        state.records[index].queueItem = nil
    }

    private mutating func needsAttention(_ index: Int, _ reason: Reason, _ now: Date, _ effects: inout [Effect]) {
        impatient.remove(state.records[index].id)
        enter(.attention, index, now, due: nil)
        // Every pause tries to take a stuck message back. No need to say each time that it did not work.
        guard state.records[index].reason != reason else { return }
        state.records[index].reason = reason
        notify(.needsAttention(reason), state.records[index].stop, &effects)
    }

    private mutating func isUnclear(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        if state.records[index].isUnwanted {
            mayStillRun(index, now, &effects)
        } else {
            needsAttention(index, .unclear, now, &effects)
        }
    }

    /// A message that is no longer wanted could not be taken back.
    private mutating func mayStillRun(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        guard let newest = activeIndices(record.id.agent, record.stop.conversation).last, newest != index else {
            needsAttention(index, .mayStillRun, now, &effects)
            return
        }
        // The conversation has stopped again since. That stop must not get a message of its own
        // as long as this one may be out there, so the doubt moves on to it.
        finish(index, record.isDismissed ? .skipped : .continuedByUser, now)
        state.records[newest].queueItem = record.queueItem
        needsAttention(newest, .mayStillRun, now, &effects)
    }

    private mutating func isQueued(_ index: Int, _ item: String?, _ now: Date, _ effects: inout [Effect]) {
        state.records[index].queueItem = item
        if state.records[index].isUnwanted {
            takeBack(index, now, &effects)
        } else {
            state.records[index].wakes = 0
            enter(.queued, index, now, due: now + timing.beforeQuietWake)
        }
    }

    private mutating func wasNotSent(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        guard !state.records[index].isUnwanted else {
            settle(index, now)
            return
        }
        guard hold(for: state.records[index].id.agent) == nil else {
            // Something has come in between, which is no failure.
            enter(.waiting, index, now, due: now)
            return
        }
        state.records[index].attempts += 1
        if state.records[index].attempts >= Count.maxAttempts {
            needsAttention(index, .sendFailed, now, &effects)
        } else {
            // Someone who just asked for it should not wait another five minutes.
            let isImpatient = impatient.contains(state.records[index].id)
            enter(.waiting, index, now, due: isImpatient ? now : now + timing.retry)
        }
    }

    /// The command has ended without saying where the message is. An empty queue only counts after a moment.
    private mutating func verify(_ index: Int, mayRetry: Bool, _ now: Date) {
        let certainAt = now + timing.beforeLooking
        state.records[index].mayRetry = mayRetry
        state.records[index].certainAt = certainAt
        // One that is not wanted any more is looked for at once: the agent can take it at any moment.
        enter(.verifying, index, now, due: state.records[index].isUnwanted ? now : certainAt)
    }

    private mutating func look(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        enter(.looking, index, now, due: now + timing.answerLimit)
        ask(.look, index, &effects)
    }

    /// Stops a record at the user's wish, taking the message back when there is one.
    private mutating func cancel(
        _ index: Int, as wanted: Record.Cancellation, _ now: Date, _ effects: inout [Effect]
    ) {
        let record = state.records[index]
        guard record.isActive else { return }
        // A pause does not undo a decision about this one stop.
        state.records[index].cancellation = wanted == .hold ? record.cancellation ?? .hold : wanted
        if record.mayHaveMessageOut {
            takeBackSoon(index, now, &effects)
        } else {
            settle(index, now)
        }
    }

    /// Every second counts: the agent can take the message at any moment.
    private mutating func takeBackSoon(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        switch state.records[index].phase {
        case .queued, .attention:
            // When a queued message has started a turn, there is most likely nothing left to take back. Make sure.
            if state.records[index].newTurn?.starter == .queue {
                look(index, now, &effects)
            } else {
                takeBack(index, now, &effects)
            }
        case .verifying:
            look(index, now, &effects)
        case .sending, .looking, .withdrawing:
            // Act on it once the answer is in.
            break
        case .waiting, .askingQuota, .checking, .remindOnly, .done:
            break
        }
    }

    private mutating func takeBack(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        enter(.withdrawing, index, now, due: now + timing.answerLimit)
        ask(.withdraw(item: state.records[index].queueItem), index, &effects)
    }

    /// Nothing is on its way any more: do what the user wanted.
    private mutating func settle(_ index: Int, _ now: Date) {
        if state.records[index].cancellation == .skipped {
            finish(index, .skipped, now)
        } else if state.records[index].newTurn != nil {
            finish(index, .continuedByUser, now)
        } else {
            state.records[index].cancellation = nil
            if state.records[index].phase != .remindOnly {
                state.records[index].reason = nil
                enter(.waiting, index, now, due: now)
            }
        }
    }

    private mutating func couldNotAsk(_ index: Int, _ reason: Reason, _ now: Date, _ effects: inout [Effect]) {
        guard surroundings.isOnline else {
            state.records[index].failedAsks = 0
            enter(.waiting, index, now, due: now + timing.askAgain)
            return
        }
        state.records[index].failedAsks += 1
        if state.records[index].failedAsks >= Count.maxFailedAsks {
            needsAttention(index, reason, now, &effects)
        } else {
            enter(.waiting, index, now, due: now + timing.askAgain)
        }
    }

    /// Applies the rules to a record nothing has been sent for.
    private mutating func reconsider(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        guard !record.isApproved else { return }
        switch verdict(for: record.stop) {
        case .remind(let reason):
            if record.phase != .remindOnly { enter(.remindOnly, index, now, due: latest(for: record.stop)) }
            state.records[index].reason = reason
        case .proceed:
            guard record.phase == .remindOnly else { return }
            state.records[index].reason = nil
            enter(.waiting, index, now, due: max(afterReset(record.stop), now))
        case .attention(let reason):
            needsAttention(index, reason, now, &effects)
        case .ignore:
            break
        }
    }

    private func verdict(for stop: QuotaStop) -> Verdict {
        Rules.verdict(for: stop, chain: state.chains[stop.conversation], settings: settings, timing: timing)
    }

    // MARK: - Small things

    private func index(of id: StopID) -> Int? {
        state.records.firstIndex { $0.id == id }
    }

    /// Oldest stop first. There is more than one only while a message for the older one is being taken back.
    private func activeIndices(_ agent: Agent, _ conversation: String) -> [Int] {
        state.records.indices.filter {
            let record = state.records[$0]
            return record.isActive && record.id.agent == agent && record.stop.conversation == conversation
        }
    }

    /// Its time may have come, but something else has to happen first.
    private func hasToWait(_ record: Record) -> Bool {
        let agent = record.id.agent
        // What has become of its message while the app was not running will be told in a moment, and that decides what to
        // do next. Taking a message back does not wait for it, nor does anything that has been asked.
        if catchingUp.contains(agent), [.verifying, .queued, .remindOnly].contains(record.phase) { return true }
        // Opening its conversation would lead to nothing now, and there are only two attempts.
        return record.phase == .queued && record.wakes < 2 && hold(for: agent) != nil
    }

    /// Another message may still be out in the same conversation: for another stop, or from the connection test.
    private func isBehindAnother(_ record: Record) -> Bool {
        underTest.contains(record.stop.conversation) || state.records.contains {
            $0.mayHaveMessageOut && $0.id != record.id && $0.id.agent == record.id.agent
                && $0.stop.conversation == record.stop.conversation
        }
    }

    /// For a record that waits.
    private func readyAt(_ record: Record) -> Date? {
        guard let due = record.due, let settled = testSettles(in: record.stop.conversation) else { return record.due }
        return max(due, settled)
    }

    private func afterReset(_ stop: QuotaStop) -> Date { stop.resetsAt + timing.afterReset }

    private func latest(for stop: QuotaStop) -> Date { stop.resetsAt + TimeInterval(settings.maxHoursLate) * 3600 }

    private func notify(_ kind: Notice.Kind, _ stop: QuotaStop, _ effects: inout [Effect]) {
        let isWanted = switch kind {
        case .waiting, .onlyReminding: settings.notifiesWaiting
        case .continued: settings.notifiesContinued
        case .needsAttention, .tooLate: settings.notifiesAttention
        case .stillExhausted: true
        }
        if isWanted { effects.append(.notify(Notice(kind, stop))) }
    }

    /// A finished record keeps the same stop from being taken for a new one, so it stays
    /// for longer than any log is looked at.
    private mutating func forgetOldRecords(_ now: Date) {
        let limit = timing.remember
        state.records.removeAll { !$0.isActive && now.timeIntervalSince($0.since) > limit }
        state.chains = state.chains.filter { now.timeIntervalSince($0.value.continuedAt) <= limit }
        state.tests = state.tests.filter { now.timeIntervalSince($0.value.sentAt) <= limit }
    }
}
