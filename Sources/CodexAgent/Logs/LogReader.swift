import Foundation
import RefillCore

/// Something the logs show for the first time.
enum LogEvent: Equatable, Sendable {
    /// The newest turn of a main conversation has begun or got further.
    case turn(conversation: String, TurnMark)
    case stopped(LoggedStop, title: String)
    /// All logs have been read once.
    case caughtUp
}

/// Keeps track of all recent conversations by reading their logs.
struct LogReader: Sendable {
    /// A weekly limit can keep a conversation waiting for seven days, and one more to be continued late.
    static let memory: TimeInterval = 8 * 24 * 3600

    private struct File: Sendable {
        var stamp: FileStamp
        var head: SessionHead?
        var log: ConversationLog?
    }

    private struct Told: Equatable, Sendable {
        var stop: LoggedStop
        var title: String
    }

    let home: CodexHome
    private let open: @Sendable (String) throws -> ConversationLog
    private var files: [String: File] = [:]
    private var names = NameIndex()
    private var toldTurns: [String: TurnMark] = [:]
    private var toldStops: [String: Told] = [:]

    init(home: CodexHome, open: @escaping @Sendable (String) throws -> ConversationLog = { try ConversationLog(path: $0) }) {
        self.home = home
        self.open = open
    }

    /// Looks at every log that has changed since the last time.
    mutating func scan(now: Date) -> [LogEvent] {
        let recent = SessionFiles.changed(since: now - Self.memory, in: home.sessions)
        files = files.filter { recent[$0.key] != nil }
        let known = Set(files.values.compactMap(\.head?.id))
        toldTurns = toldTurns.filter { known.contains($0.key) }
        toldStops = toldStops.filter { known.contains($0.value.stop.conversation) }
        for (path, stamp) in recent { read(path, stamp) }
        names.refresh(path: home.names)
        return news()
    }

    /// Looks at some logs only.
    mutating func check(_ paths: some Sequence<String>) -> [LogEvent] {
        for path in Set(paths) where path.hasPrefix(home.sessions + "/") {
            guard let name = path.split(separator: "/").last, SessionFiles.isLog(name) else { continue }
            if let stamp = FileStamp(path: path) { read(path, stamp) } else { files[path] = nil }
        }
        names.refresh(path: home.names)
        return news()
    }

    /// False while a log is half written or just being replaced.
    var hasReadEverything: Bool { files.values.allSatisfy { $0.log != nil } }

    /// Everything that stands still right now.
    var stops: [LoggedStop] { StopFinder(logs: logs).stops() }

    /// Conversations of the desktop app that have nothing to do, the last used one first. Not those the user has
    /// interrupted: Codex leaves their queue alone.
    var idle: [Conversation] {
        logs.values
            .filter { $0.isMain && $0.head.origin == .desktop }
            .compactMap { log in
                guard let turn = log.ownTurn else { return nil }
                switch turn.end {
                case .completed, .failed: break
                case .running, .aborted, .outOfQuota: return nil
                }
                return Conversation(id: log.head.id, title: names.title(of: log.head.id, folder: log.head.folder), lastUsed: turn.writtenAt)
            }
            .sorted { ($0.lastUsed, $0.id) > ($1.lastUsed, $1.id) }
    }

    private mutating func read(_ path: String, _ stamp: FileStamp) {
        var file = files[path] ?? File(stamp: stamp)
        guard files[path] == nil || file.stamp != stamp || file.log == nil else { return }
        file.stamp = stamp
        // Problems are left for the next look: the file may be half written or just being replaced.
        if file.head == nil { file.head = try? ConversationLog.head(path: path) }
        if file.head != nil {
            do {
                if file.log == nil { file.log = try open(path) } else { try file.log?.update(path: path) }
            } catch {
                file.log = nil
            }
        }
        files[path] = file
    }

    /// One entry per conversation. Some have two logs; the one with the newer turn counts.
    private var logs: [String: StopFinder.Log] {
        var logs: [String: StopFinder.Log] = [:]
        for file in files.values {
            guard let head = file.head, let log = file.log else { continue }
            let entry = StopFinder.Log(head: head, last: log.last, windows: log.windows, access: log.access)
            if let other = logs[head.id], !isNewer(entry, than: other) { continue }
            logs[head.id] = entry
        }
        return logs
    }

    private func isNewer(_ log: StopFinder.Log, than other: StopFinder.Log) -> Bool {
        (log.last?.writtenAt ?? .distantPast, log.head.createdAt) > (other.last?.writtenAt ?? .distantPast, other.head.createdAt)
    }

    /// Turns first, then stops, so that nobody hears of a stop before the turn it ended.
    private mutating func news() -> [LogEvent] {
        let logs = logs
        var events: [LogEvent] = []

        let turns = logs.values
            .filter { $0.isMain && $0.head.origin != .other }
            .compactMap { log in log.ownTurn.map { (log.head.id, $0) } }
            .sorted { ($0.1.writtenAt, $0.0) < ($1.1.writtenAt, $1.0) }
        for (conversation, turn) in turns where toldTurns[conversation] != turn {
            toldTurns[conversation] = turn
            events.append(.turn(conversation: conversation, turn))
        }

        for stop in StopFinder(logs: logs).stops() {
            let told = Told(stop: stop, title: names.title(of: stop.conversation, folder: stop.folder))
            guard toldStops[stop.turn] != told else { continue }
            toldStops[stop.turn] = told
            events.append(.stopped(stop, title: told.title))
        }
        return events
    }
}
