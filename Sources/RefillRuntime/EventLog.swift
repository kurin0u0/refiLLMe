import Foundation
import RefillCore

/// What happened and when, to find out later why something was or was not continued. People may send it to others,
/// so it holds no names of conversations and nothing from them, only the ends of their ids.
public final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private let older: URL
    private let limit: Int
    private var handle: FileHandle?
    private var size = 0

    /// Keeps the last one or two times `limit` bytes.
    public init(folder: URL, limit: Int = 1 << 20) {
        file = folder.appendingPathComponent("refillme.log")
        older = folder.appendingPathComponent("refillme.old.log")
        self.limit = limit
    }

    /// Takes out what is private, wherever the text comes from.
    public func add(_ text: String, at date: Date = Date()) {
        let line = Data("\(date.formatted(.iso8601)) \(LogText.clean(text))\n".utf8)
        lock.withLock {
            // Nothing depends on this file, so a full disk only costs a few lines.
            if size + line.count > limit { startOver() }
            if handle == nil { open() }
            do {
                try handle?.write(contentsOf: line)
                size += line.count
            } catch {
                handle = nil
            }
        }
    }

    /// Both files, oldest line first. Cleaned once more, because an earlier version that let more through may have written them.
    public var contents: String {
        let texts = lock.withLock {
            [older, file].compactMap { try? Data(contentsOf: $0) }.map { String(decoding: $0, as: UTF8.self) }
        }
        // Each file by itself: the last line of the older one may have been cut short.
        return texts.flatMap { $0.split(whereSeparator: \.isNewline) }.map { LogText.clean(String($0)) + "\n" }.joined()
    }

    public func add(_ progress: ConnectionTest.Progress, conversation: String) {
        add("test in \(LogText.short(conversation)): \(progress)")
    }

    /// The log, and above it how things are right now.
    public func report(about app: String, health: [Agent: AgentHealth], snapshot: Runner.Snapshot) -> String {
        var lines = [app, LogText.settings(snapshot.settings)]
        for agent in Agent.allCases {
            guard let health = health[agent] else { continue }
            let others = health.otherTools.map(\.name).joined(separator: ", ")
            lines.append("\(agent.rawValue): \(health.status)\(others.isEmpty ? "" : ", next to \(others)")")
        }
        lines += snapshot.state.records.map(LogText.record)
        return lines.map { LogText.clean($0) }.joined(separator: "\n") + "\n\n" + contents
    }

    private func open() {
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        handle = try? FileHandle(forWritingTo: file)
        size = Int((try? handle?.seekToEnd()) ?? 0)
        if size > limit { startOver() }
    }

    private func startOver() {
        try? handle?.close()
        handle = nil
        size = 0
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.removeItem(at: older)
        try? FileManager.default.moveItem(at: file, to: older)
    }
}

/// How things are written into the log.
enum LogText {
    /// Enough to tell conversations apart, too little to open one.
    static func short(_ id: String) -> String { "…" + id.suffix(6) }

    /// Error messages come from outside and can contain anything. Takes out the user's folders and addresses, and whatever
    /// is long enough to be a key.
    static func clean(_ text: String, home: String = NSHomeDirectory()) -> String {
        let text = text
            .replacingOccurrences(of: home, with: "~")
            .replacing(/\/(?:Users|home)\/[^\/\s]+/, with: "~")
            .replacing(/~\/(?!\.codex\b)[^"'`:\n]*/, with: "~/…")
            .replacing(/[^\s@"'<(]+@[^\s@"'>)]+/, with: "…@…")
            .replacing(/[A-Za-z0-9_\-+=]{24,}/) { short(String($0.output)) }
            .replacing(/\s+/, with: " ")
        return text.count > 500 ? text.prefix(500) + "…" : text
    }

    static func record(_ record: Record) -> String {
        [stop(record.stop.id) + ":", record.phase.rawValue, record.reason?.rawValue, record.outcome?.rawValue, record.isDismissed ? "dismissed" : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    static func stop(_ id: StopID) -> String { "\(id.agent.rawValue) stop \(short(id.turn))" }
    private static func time(_ date: Date) -> String { date.formatted(.iso8601) }

    /// Nil for what is not worth a line.
    static func event(_ event: Event) -> String? {
        switch event {
        case .stopped(let stop):
            var words = [
                self.stop(stop.id), "in", short(stop.conversation), "at", time(stop.stoppedAt) + ",", stop.window.rawValue, "until",
                time(stop.resetsAt) + ",", "access", stop.access.rawValue,
            ]
            if stop.resetIsEstimate { words.append("(estimate)") }
            if !stop.originIsKnown { words.append("(unknown origin)") }
            return words.joined(separator: " ")
        case .turnStarted(let agent, let conversation, let turn):
            return "\(agent.rawValue) \(short(conversation)): turn \(short(turn.id)) began, by \(turn.starter.rawValue)"
        case .turnEnded(let agent, let conversation, let turn):
            return "\(agent.rawValue) \(short(conversation)): turn \(short(turn)) ended"
        case .answer(let number, let answer): return "answer \(number): \(self.answer(answer))"
        case .skip(let id): return "user: skip \(stop(id))"
        case .continueAfterReset(let id): return "user: continue \(stop(id)) after the reset"
        case .continueNow(let id): return "user: continue \(stop(id)) now"
        case .setPaused(let isPaused): return isPaused ? "user: pause" : "user: resume"
        case .changeSettings(let settings): return "user: settings, " + self.settings(settings)
        case .setQuitting(let isQuitting): return isQuitting ? "quitting" : "not quitting after all"
        case .test(let agent, let conversation, let step): return "\(agent.rawValue) \(short(conversation)): test \(step)"
        case .launched: return "launched"
        case .caughtUp(let agent): return "\(agent.rawValue): all logs read"
        case .blocked(let agent, let block): return "\(agent.rawValue): \(block.map { "blocked, \($0)" } ?? "not blocked")"
        case .tick: return nil
        }
    }

    static func effect(_ effect: Effect) -> String {
        switch effect {
        case .ask(let question): "question \(question.number): \(kind(question.kind)) for \(stop(question.stop)) in \(short(question.conversation))"
        case .wake(let id, _, let quietly): "open the conversation of \(stop(id))\(quietly ? " in the background" : "")"
        case .notify(let notice): "notice: \(self.notice(notice.kind)) for \(stop(notice.stop.id))"
        }
    }

    static func surroundings(_ now: Surroundings) -> String {
        "Mac: \(now.isOnline ? "online" : "offline or asleep"), \(now.isOnPower ? "on power" : "on battery"), lid \(now.isLidClosed ? "closed" : "open")"
    }

    static func settings(_ settings: Settings) -> String {
        [
            settings.setUpAt.map { "set up at \(time($0))" } ?? "not set up", "full access \(settings.fullAccess.rawValue)",
            "weekly \(settings.continuesAfterWeekly)", "at most \(settings.maxInARow) in a row", "at most \(settings.maxHoursLate) h late",
            "left to others: \(settings.unmanaged.map(\.rawValue).sorted().joined(separator: " "))",
            "harmless: \(settings.harmlessTools.sorted().joined(separator: " "))",
        ].joined(separator: ", ")
    }

    private static func kind(_ kind: Question.Kind) -> String {
        switch kind {
        case .quota: "quota"
        case .movedOn: "new turn?"
        case .send: "send"
        case .look: "in the queue?"
        case .withdraw: "take back"
        }
    }

    private static func notice(_ kind: Notice.Kind) -> String {
        switch kind {
        case .waiting: "waiting"
        case .onlyReminding(let reason): "only reminding, \(reason.rawValue)"
        case .continued: "continued"
        case .needsAttention(let reason): "needs attention, \(reason.rawValue)"
        case .tooLate: "too late"
        case .stillExhausted: "still exhausted"
        }
    }

    private static func answer(_ answer: Answer) -> String {
        switch answer {
        case .quota(.available): "available"
        case .quota(.exhausted(let window, let resetsAt)): "\(window.rawValue) used up until \(time(resetsAt))"
        case .movedOn(.no): "no"
        case .movedOn(.yes(let turn)): "yes, turn \(short(turn.id))"
        case .sent(.queued(let item)): "queued as \(item.map(short) ?? "?")"
        case .sent(.notStarted(let reason)): "not started: \(reason)"
        case .sent(.failed(let reason)): "failed: \(reason)"
        case .sent(.unclear(let reason)): "unclear: \(reason)"
        case .looked(.found(let item)): "yes, \(short(item))"
        case .looked(.missing): "no"
        case .withdrawn(.withdrawn): "taken back"
        case .withdrawn(.gone): "no longer in the queue"
        case .withdrawn(.failed(let reason)): "failed: \(reason)"
        case .quota(.unreadable(let reason)), .movedOn(.unreadable(let reason)), .looked(.unreadable(let reason)): "unreadable: \(reason)"
        }
    }
}
