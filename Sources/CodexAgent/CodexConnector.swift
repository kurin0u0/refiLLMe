import Foundation
import RefillCore

/// Codex, as the rest of the app sees it.
public final class CodexConnector: AgentConnector {
    public struct Options: Sendable {
        /// How often the logs are looked at when nothing reports a change.
        public var interval: Duration = .seconds(30)
        public var questionLimit: Duration = .seconds(45)
        /// Codex waits when its queue is locked by another program, so give it time.
        public var sendLimit: Duration = .seconds(120)
        /// A stop should be in the list within a minute, so do not wait longer than this for exact figures.
        public var stopQuestionLimit: Duration = .seconds(15)
        public var now: @Sendable () -> Date = { Date() }

        public init() {}
    }

    public let agent = Agent.codex
    public let events: AsyncStream<Event>
    private let report: AsyncStream<Event>.Continuation
    private let watcher: LogWatcher
    private let codex: @Sendable () async -> CodexCommand?
    private let open: @Sendable (URL, _ inBackground: Bool) async -> Void
    private let options: Options

    /// - Parameters:
    ///   - codex: The command to use right now, or nil when there is none.
    ///   - open: Opens a link, without bringing the app to the front when asked to.
    public init(
        home: CodexHome,
        codex: @escaping @Sendable () async -> CodexCommand?,
        open: @escaping @Sendable (URL, _ inBackground: Bool) async -> Void,
        options: Options = Options()
    ) {
        self.codex = codex
        self.open = open
        self.options = options
        watcher = LogWatcher(home: home, interval: options.interval, now: options.now)
        (events, report) = AsyncStream.makeStream(of: Event.self)
    }

    /// Starts reading the logs. Runs until the task is cancelled.
    public func follow() async {
        await watcher.start()
        var turns: [String: String] = [:]
        var endedTurns: [String: String] = [:]
        var lastAnswer: (answer: QuotaAnswer, at: Date)?
        for await event in watcher.events {
            switch event {
            case .turn(let conversation, let turn):
                if turns.updateValue(turn.id, forKey: conversation) != turn.id {
                    report.yield(.turnStarted(.codex, conversation: conversation, NewTurn(
                        id: turn.id, startedAt: turn.startedAt, starter: turn.starter
                    )))
                }
                if turn.end != .running, endedTurns.updateValue(turn.id, forKey: conversation) != turn.id {
                    report.yield(.turnEnded(.codex, conversation: conversation, turn: turn.id))
                }
            case .stopped(let stop, let title):
                let now = options.now()
                // One answer serves all conversations that stopped before it was given.
                if stop.canUseLiveQuota(now: now), lastAnswer.map({ $0.at < stop.stoppedAt || now.timeIntervalSince($0.at) > 30 }) ?? true {
                    lastAnswer = (await quota(within: options.stopQuestionLimit), options.now())
                }
                report.yield(.stopped(stop.quotaStop(title: title, live: lastAnswer?.answer, now: now)))
            case .caughtUp:
                report.yield(.caughtUp(.codex))
            }
        }
        await watcher.stop()
    }

    // MARK: - Questions

    public func quota() async -> QuotaAnswer { await quota(within: options.questionLimit) }

    private func quota(within limit: Duration) async -> QuotaAnswer {
        do {
            return try await talk(limit: limit) { server in
                try await server.ask("account/rateLimits/read", AppServer.Nothing(), for: RateLimits.self)
            }.answer(now: options.now())
        } catch {
            return .unreadable(Self.text(error))
        }
    }

    public func movedOn(_ conversation: String, from turn: String, since: Date) async -> MovedOnAnswer {
        do {
            return try await turns(of: conversation).answer(from: turn, since: since)
        } catch {
            return .unreadable(Self.text(error))
        }
    }

    public func lastTurn(of conversation: String) async -> LastTurn {
        do {
            return try await turns(of: conversation).last
        } catch {
            return .unreadable(Self.text(error))
        }
    }

    private func turns(of conversation: String) async throws -> TurnList {
        try await talk(limit: options.questionLimit) { server in
            try await server.ask("thread/turns/list", TurnList.Question(threadId: conversation), for: TurnList.self)
        }
    }

    public func idleConversations() async -> [Conversation] { await watcher.idleConversations() }

    // MARK: - Sending

    public func send(
        _ text: String, to conversation: String, ifWanted: @Sendable () async -> Bool
    ) async -> SendResult {
        guard let codex = await codex() else { return .notStarted("Codex was not found") }
        guard await ifWanted() else { return .notStarted("no longer wanted") }
        let message = ContinueMessage.isOurs(text) ? text : ContinueMessage.marker + " " + text
        let result = await Command.run(
            codex.path, ["queue", "--thread", conversation, "--message", message],
            environment: codex.environment, limit: options.sendLimit
        )
        switch result {
        case .ended(0, let output, _): return .queued(item: Self.queuedItem(in: output))
        case .ended(let status, _, let complaint): return .failed("exit \(status): \(complaint.prefix(300))")
        case .cutShort: return .unclear("cut short")
        case .notStarted(let reason): return .notStarted(reason)
        }
    }

    /// `Queued message <item> for thread <conversation>.`
    static func queuedItem(in output: String) -> String? {
        for line in output.split(separator: "\n") {
            let words = line.split(separator: " ")
            if words.count >= 5, words[0] == "Queued", words[1] == "message", words[3] == "for" { return String(words[2]) }
        }
        return nil
    }

    public func findQueued(in conversation: String) async -> QueueAnswer {
        do {
            let items = try await talk(isExperimental: true, limit: options.questionLimit) { server in
                try await Self.ourItems(in: conversation, server)
            }
            return items.first.map { .found(item: $0) } ?? .missing
        } catch {
            return .unreadable(Self.text(error))
        }
    }

    public func withdraw(_ item: String?, from conversation: String) async -> WithdrawResult {
        do {
            return try await talk(isExperimental: true, limit: options.questionLimit) { server in
                var items = try await Self.ourItems(in: conversation, server)
                if let item, !items.contains(item) { items.append(item) }
                var result = WithdrawResult.gone
                for item in items {
                    let answer = try await server.ask(
                        "thread/queue/delete", QueueDeletion.Question(threadId: conversation, queuedSubmissionId: item), for: QueueDeletion.self
                    )
                    if answer.deleted { result = .withdrawn }
                }
                return result
            }
        } catch {
            return .failed(Self.text(error))
        }
    }

    private static func ourItems(in conversation: String, _ server: AppServer) async throws -> [String] {
        var items: [String] = []
        var cursor: String?
        repeat {
            let page = try await server.ask("thread/queue/list", QueueList.Question(threadId: conversation, cursor: cursor), for: QueueList.self)
            items += page.data.filter(\.isOurs).map(\.id)
            cursor = page.nextCursor
        } while cursor != nil
        return items
    }

    public func wake(_ conversation: String, quietly: Bool) async {
        guard let url = Self.link(to: conversation, quietly: quietly) else { return }
        await open(url, quietly)
    }

    /// `wake` loads a conversation without showing it. It is not documented; the other one is.
    public static func link(to conversation: String, quietly: Bool) -> URL? {
        guard conversation.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return URL(string: "codex://threads/\(quietly ? "wake/" : "")\(conversation)")
    }

    // MARK: - Small things

    private func talk<Result>(
        isExperimental: Bool = false, limit: Duration, _ body: (AppServer) async throws -> Result
    ) async throws -> Result {
        guard let codex = await codex() else { throw AppServer.Failure.notStarted("Codex was not found") }
        return try await AppServer.talk(to: codex, isExperimental: isExperimental, limit: limit, body)
    }

    private static func text(_ error: any Error) -> String {
        (error as? AppServer.Failure)?.text ?? (error as NSError).localizedDescription
    }
}

extension LoggedStop {
    /// What Codex says about the quota right now has to do with a stop only when that has just happened.
    /// Later it can be about another limit, which another conversation ran into.
    private func isFresh(now: Date) -> Bool { now.timeIntervalSince(stoppedAt) < 10 * 60 }

    func canUseLiveQuota(now: Date) -> Bool { isFresh(now: now) || limit == nil }

    /// Joins what the log knows with what Codex says now.
    func quotaStop(title: String, live: QuotaAnswer?, now: Date) -> QuotaStop {
        var stop = QuotaStop(
            id: StopID(agent: .codex, turn: turn), conversation: conversation, title: title, stoppedAt: stoppedAt,
            // Nobody knows. Five hours is the longest the short limit can take, and the quota is asked again then.
            window: .fiveHour, resetsAt: stoppedAt + 5 * 3600, resetIsEstimate: true,
            access: access, originIsKnown: originIsKnown
        )
        if let limit {
            stop.window = limit.window
            stop.resetsAt = limit.resetsAt
            stop.resetIsEstimate = !limit.isCertain
        }
        switch live {
        case .exhausted(let window, let resetsAt) where isFresh(now: now):
            stop.window = window
            stop.resetsAt = resetsAt
            stop.resetIsEstimate = false
        case .available where limit == nil:
            // Usable again already, and the log does not say otherwise.
            stop.resetsAt = stoppedAt
        case .exhausted, .available, .unreadable, nil:
            break
        }
        return stop
    }
}
