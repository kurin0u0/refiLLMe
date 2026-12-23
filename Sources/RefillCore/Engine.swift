import Foundation

/// Something that happened.
public enum Event: Equatable, Sendable {
    // From an agent.
    case stopped(QuotaStop)
    case turnStarted(Agent, conversation: String, NewTurn)
    /// To the question with this number.
    case answer(Int, Answer)

    // From the user.
    case skip(StopID)
    case continueAfterReset(StopID)
    case continueNow(StopID)
    case setPaused(Bool)
    case changeSettings(Settings)
    /// Takes back what is still queued. Quit once `Engine.isSettled`.
    case prepareToQuit

    // From the Mac.
    case launched
    case surroundings(Surroundings)
    case tick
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
    public var isOnline = true
    public var isOnPower = true
    public var isLidClosed = false
    /// Agents that must not be sent anything right now, and why.
    public var blocked: [Agent: Block] = [:]

    public enum Block: Equatable, Sendable {
        /// Another tool also continues conversations and the user has not chosen yet.
        case otherTool(String)
        /// Missing, too old, or changed in a way we do not understand.
        case unusable(String)
    }

    public init() {}
}

/// Why nothing is sent although the time has come.
public enum Hold: Equatable, Sendable {
    case paused
    case blocked(Surroundings.Block)
    case offline
    case lidClosed
}

/// Decides. It gets every event together with the time and answers with what to do;
/// it never touches a file, a process or the clock itself.
public struct Engine: Sendable {
    public private(set) var state: State
    public private(set) var settings: Settings
    public private(set) var surroundings: Surroundings
    /// Records whose "continue now" is still waiting for an answer.
    private var impatient: Set<StopID> = []
    /// The one question about each record whose answer still counts.
    private var open: [StopID: Int] = [:]
    private var lastNumber = 0
    private var isQuitting = false
    private let timing: Timing

    public init(
        state: State = State(), settings: Settings = Settings(), surroundings: Surroundings = Surroundings(),
        timing: Timing = Timing()
    ) {
        self.state = state
        self.settings = settings
        self.surroundings = surroundings
        self.timing = timing
    }

    public mutating func handle(_ event: Event, now: Date) -> [Effect] {
        var effects: [Effect] = []
        switch event {
        case .stopped(let stop):
            stopped(stop, now, &effects)
        case .turnStarted(let agent, let conversation, let turn):
            turnStarted(agent, conversation, turn, now, &effects)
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
        case .prepareToQuit:
            isQuitting = true
            holdEverything(now, &effects)
        case .changeSettings(let new):
            settings = new
            applyRulesAgain(now, &effects)
        case .launched:
            launched(now, &effects)
        case .surroundings(let new):
            surroundings = new
            if !new.isOnline {
                for index in state.records.indices { state.records[index].troubleSince = nil }
            }
        case .tick:
            break
        }
        advance(now, &effects)
        forgetOldRecords(now)
        return effects
    }

    // MARK: - Questions about the state

    /// When `tick` is next needed. A record that is held back, or whose turn has not come because
    /// another one is being sent, waits for an event instead.
    public func nextDue() -> Date? {
        let busy = Set(state.records.lazy.filter(\.phase.isBusy).map(\.id.agent))
        return state.records.compactMap { record in
            if record.phase == .waiting, busy.contains(record.id.agent) || hold(for: record.id.agent) != nil { return nil }
            return record.due
        }.min()
    }

    public func hold(for agent: Agent) -> Hold? {
        if state.isPaused || isQuitting { return .paused }
        if let block = surroundings.blocked[agent] { return .blocked(block) }
        if !surroundings.isOnline { return .offline }
        if surroundings.isLidClosed, !surroundings.isOnPower { return .lidClosed }
        return nil
    }

    /// True while a conversation waits for its reset, so the Mac should not fall asleep.
    public var isWaiting: Bool {
        !state.isPaused && state.records.contains { $0.phase == .waiting || $0.phase.isBusy || $0.phase == .queued }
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

    public func record(_ id: StopID) -> Record? {
        state.records.first { $0.id == id }
    }

    // MARK: - From an agent

    private mutating func stopped(_ stop: QuotaStop, _ now: Date, _ effects: inout [Effect]) {
        if let index = index(of: stop.id) {
            update(index, with: stop, now)
            return
        }
        guard now <= latest(for: stop) else { return }

        // The conversation stopped again, so whatever came before is over.
        if let earlier = activeIndex(stop.id.agent, stop.conversation) {
            guard state.records[earlier].stop.stoppedAt <= stop.stoppedAt else { return }
            let turn = NewTurn(id: stop.id.turn, startedAt: stop.stoppedAt, starter: .unknown)
            supersede(earlier, by: turn, now, &effects)
        }

        if var chain = state.chains[stop.conversation], chain.startedTurn == stop.id.turn {
            let wasQuick = stop.stoppedAt.timeIntervalSince(chain.continuedAt) < timing.turnedAway
            chain.turnedAway = wasQuick ? chain.turnedAway + 1 : 0
            state.chains[stop.conversation] = chain
        } else {
            state.chains[stop.conversation] = nil
        }

        var record = Record(stop: stop, phase: .waiting, since: now)
        switch Rules.verdict(for: stop, chain: state.chains[stop.conversation], settings: settings) {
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
    private mutating func update(_ index: Int, with stop: QuotaStop, _ now: Date) {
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
        reconsider(index, now)
    }

    private mutating func turnStarted(
        _ agent: Agent, _ conversation: String, _ turn: NewTurn, _ now: Date, _ effects: inout [Effect]
    ) {
        if let index = activeIndex(agent, conversation) {
            let record = state.records[index]
            guard turn.id != record.id.turn, turn.startedAt >= record.stop.stoppedAt.addingTimeInterval(-1) else { return }
            supersede(index, by: turn, now, &effects)
        } else if let chain = state.chains[conversation], chain.startedTurn != turn.id, turn.starter != .queue,
                  turn.startedAt > chain.continuedAt {
            // The user has taken over again.
            state.chains[conversation] = nil
        }
    }

    /// The conversation has a newer turn than the one that stopped.
    private mutating func supersede(_ index: Int, by turn: NewTurn, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        let mayBeOurs = record.mayHaveMessageOut
        guard mayBeOurs, turn.starter != .user else {
            if mayBeOurs {
                // The user was faster. Take our message back, or it would run after theirs.
                cancel(index, as: .continuedByUser, now, &effects)
            } else {
                finish(index, .continuedByUser, now)
            }
            state.chains[record.stop.conversation] = nil
            return
        }

        var chain = state.chains[record.stop.conversation] ?? Chain(startedTurn: turn.id, continuedAt: now, inARow: 0)
        chain.startedTurn = turn.id
        chain.continuedAt = now
        chain.inARow += 1
        state.chains[record.stop.conversation] = chain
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
            state.records[index].troubleSince = nil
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
            reconsider(index, now)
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
            state.records[index].troubleSince = nil
            impatient.remove(state.records[index].id)
            guard hold(for: state.records[index].id.agent) == nil else {
                enter(.waiting, index, now, due: now)
                return
            }
            reconsider(index, now)
            guard state.records[index].phase == .checking else {
                if let reason = state.records[index].reason {
                    notify(.onlyReminding(reason), state.records[index].stop, &effects)
                }
                return
            }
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
            state.records[index].mayRetry = true
            enter(.verifying, index, now, due: now + timing.beforeLooking)
        case .unclear:
            state.records[index].mayRetry = false
            enter(.verifying, index, now, due: now + timing.beforeLooking)
        }
    }

    private mutating func looked(_ index: Int, _ answer: QueueAnswer, _ now: Date, _ effects: inout [Effect]) {
        switch answer {
        case .found(let item):
            isQueued(index, item, now, &effects)
        case .missing where state.records[index].mayRetry:
            wasNotSent(index, now, &effects)
        case .missing, .unreadable:
            let wasCancelled = state.records[index].cancellation != nil
            needsAttention(index, wasCancelled ? .mayStillRun : .unclear, now, &effects)
        }
    }

    private mutating func withdrawn(_ index: Int, _ result: WithdrawResult, _ now: Date, _ effects: inout [Effect]) {
        switch result {
        case .withdrawn:
            state.records[index].queueItem = nil
            settle(index, now)
        case .gone where state.records[index].reason == .unclear:
            // It was never seen in the queue, and it is not there now.
            if state.records[index].cancellation == .hold {
                state.records[index].cancellation = nil
                enter(.attention, index, now, due: nil)
            } else {
                settle(index, now)
            }
        case .gone:
            // Taken a moment ago. Its turn should show up any second; no more waking.
            state.records[index].wakes = 2
            enter(.queued, index, now, due: now + timing.afterWake)
        case .failed:
            needsAttention(index, .mayStillRun, now, &effects)
        }
    }

    // MARK: - From the user

    private mutating func skip(_ id: StopID, _ now: Date, _ effects: inout [Effect]) {
        guard let index = index(of: id) else { return }
        impatient.remove(id)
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
            state.records[index].wakes = 0
            state.records[index].attempts = 0
            enter(.verifying, index, now, due: now)
        case (.waiting, _), (.remindOnly, _), (.attention, _):
            impatient.insert(id)
            state.records[index].attempts = 0
            state.records[index].troubleSince = nil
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
                reconsider(index, now)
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
        for index in state.records.indices {
            switch state.records[index].phase {
            case .askingQuota, .checking:
                enter(.waiting, index, now, due: now)
            case .sending:
                // It was on its way when the app went down. Nobody knows, so never again.
                state.records[index].mayRetry = false
                enter(.verifying, index, now, due: now + timing.beforeLooking)
            case .looking:
                enter(.verifying, index, now, due: now)
            case .withdrawing:
                takeBack(index, now, &effects)
            case .waiting, .verifying, .queued, .remindOnly, .attention, .done:
                break
            }
        }
    }

    /// Does whatever has become due.
    private mutating func advance(_ now: Date, _ effects: inout [Effect]) {
        for index in state.records.indices {
            guard let due = state.records[index].due, due <= now else { continue }
            let record = state.records[index]
            switch record.phase {
            case .askingQuota:
                couldNotAsk(index, .quotaUnreadable, now, &effects)
            case .checking:
                couldNotAsk(index, .conversationUnreadable, now, &effects)
            case .sending:
                sent(index, .unclear("no answer"), now, &effects)
            case .verifying:
                enter(.looking, index, now, due: now + timing.answerLimit)
                ask(.look, index, &effects)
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
    }

    /// Takes the next conversation whose time has come, earliest stop first, one at a time.
    private mutating func startNext(_ agent: Agent, _ now: Date, _ effects: inout [Effect]) {
        for index in state.records.indices where state.records[index].id.agent == agent
            && state.records[index].phase == .waiting && now > latest(for: state.records[index].stop) {
            finish(index, .tooLate, now)
            notify(.tooLate, state.records[index].stop, &effects)
        }
        guard hold(for: agent) == nil,
              !state.records.contains(where: { $0.id.agent == agent && $0.phase.isBusy }),
              let index = state.records.firstIndex(where: { record in
                  guard let due = record.due else { return false }
                  return record.id.agent == agent && record.phase == .waiting && due <= now
              })
        else { return }
        enter(.askingQuota, index, now, due: now + timing.answerLimit)
        ask(.quota, index, &effects)
    }

    /// Queued, but no turn yet: open the conversation, first quietly, then the ordinary way.
    private mutating func nudge(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        let record = state.records[index]
        guard record.wakes < 2 else {
            needsAttention(index, record.cancellation == nil ? .queuedNotStarted : .mayStillRun, now, &effects)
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
        state.records[index].reason = reason
        notify(.needsAttention(reason), state.records[index].stop, &effects)
    }

    private mutating func isQueued(_ index: Int, _ item: String?, _ now: Date, _ effects: inout [Effect]) {
        state.records[index].queueItem = item
        if state.records[index].cancellation != nil {
            takeBack(index, now, &effects)
        } else {
            state.records[index].wakes = 0
            enter(.queued, index, now, due: now + timing.beforeQuietWake)
        }
    }

    private mutating func wasNotSent(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        guard state.records[index].cancellation == nil else {
            settle(index, now)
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

    /// Stops a record at the user's wish, taking the message back when there is one.
    private mutating func cancel(
        _ index: Int, as wanted: Record.Cancellation, _ now: Date, _ effects: inout [Effect]
    ) {
        // A pause does not undo a decision about this one stop.
        let cancellation = wanted == .hold ? state.records[index].cancellation ?? .hold : wanted
        switch state.records[index].phase {
        case .waiting, .askingQuota, .checking, .remindOnly:
            state.records[index].cancellation = cancellation
            settle(index, now)
        case .sending, .verifying, .looking, .withdrawing:
            // Act on it once the answer is in.
            state.records[index].cancellation = cancellation
        case .queued:
            state.records[index].cancellation = cancellation
            takeBack(index, now, &effects)
        case .attention:
            let mayHaveMessageOut = state.records[index].mayHaveMessageOut
            state.records[index].cancellation = cancellation
            if mayHaveMessageOut { takeBack(index, now, &effects) } else { settle(index, now) }
        case .done:
            break
        }
    }

    private mutating func takeBack(_ index: Int, _ now: Date, _ effects: inout [Effect]) {
        enter(.withdrawing, index, now, due: now + timing.answerLimit)
        ask(.withdraw(item: state.records[index].queueItem), index, &effects)
    }

    /// Nothing is on its way any more: do what the user wanted.
    private mutating func settle(_ index: Int, _ now: Date) {
        switch state.records[index].cancellation {
        case .skipped:
            finish(index, .skipped, now)
        case .continuedByUser:
            finish(index, .continuedByUser, now)
        case .hold, nil:
            state.records[index].cancellation = nil
            if state.records[index].phase != .remindOnly {
                state.records[index].reason = nil
                enter(.waiting, index, now, due: now)
            }
        }
    }

    private mutating func couldNotAsk(_ index: Int, _ reason: Reason, _ now: Date, _ effects: inout [Effect]) {
        guard surroundings.isOnline else {
            state.records[index].troubleSince = nil
            enter(.waiting, index, now, due: now + timing.askAgain)
            return
        }
        let since = state.records[index].troubleSince ?? now
        state.records[index].troubleSince = since
        if now.timeIntervalSince(since) >= timing.giveUpAsking {
            needsAttention(index, reason, now, &effects)
        } else {
            enter(.waiting, index, now, due: now + timing.askAgain)
        }
    }

    /// Applies the rules to a record nothing has been sent for.
    private mutating func reconsider(_ index: Int, _ now: Date) {
        let record = state.records[index]
        guard !record.isApproved else { return }
        switch Rules.verdict(for: record.stop, chain: state.chains[record.stop.conversation], settings: settings) {
        case .remind(let reason):
            if record.phase != .remindOnly { enter(.remindOnly, index, now, due: latest(for: record.stop)) }
            state.records[index].reason = reason
        case .proceed:
            guard record.phase == .remindOnly else { return }
            state.records[index].reason = nil
            enter(.waiting, index, now, due: max(afterReset(record.stop), now))
        case .ignore, .attention:
            break
        }
    }

    // MARK: - Small things

    private func index(of id: StopID) -> Int? {
        state.records.firstIndex { $0.id == id }
    }

    private func activeIndex(_ agent: Agent, _ conversation: String) -> Int? {
        state.records.firstIndex { $0.isActive && $0.id.agent == agent && $0.stop.conversation == conversation }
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
    }
}
