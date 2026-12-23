import Foundation
import RefillCore

/// Every quota stop the logs still know of, also those that are long over.
/// Only for comparing with what really happened; the app looks at the present.
public enum LogHistory {
    public struct Stop: Equatable, Sendable {
        public var turn: String
        public var conversation: String
        public var stoppedAt: Date
        public var isSubtask: Bool
    }

    /// Reads whole logs, so this takes a while.
    public static func stops(in home: CodexHome, since date: Date) -> [Stop] {
        var found: [String: Stop] = [:]
        for path in SessionFiles.changed(since: date, in: home.sessions).keys {
            guard let head = try? ConversationLog.head(path: path), !head.isHelper, head.origin != .other,
                  let scanner = try? LineScanner(path: path)
            else { continue }
            defer { scanner.close() }
            _ = try? scanner.forward(from: 0) { line in
                guard let kind = LineKind(head: try scanner.head(of: line)), case .turnCompleted = kind,
                      let turn = LogParser.turn(try scanner.whole(line), kind: kind), turn.end == .outOfQuota,
                      !turn.isCopied(into: head), let endedAt = turn.endedAt, endedAt >= date
                else { return }
                // A turn is told once, by its main conversation if that stopped as well.
                let isSubtask = head.parent != nil || head.family != nil
                if let other = found[turn.rootID], !other.isSubtask || isSubtask { return }
                found[turn.rootID] = Stop(
                    turn: turn.rootID, conversation: head.family ?? head.parent ?? head.id, stoppedAt: endedAt, isSubtask: isSubtask
                )
            }
        }
        return found.values.sorted { ($0.stoppedAt, $0.turn) < ($1.stoppedAt, $1.turn) }
    }

    /// What is waiting right now, without names.
    public static func waiting(in home: CodexHome, now: Date) -> [LoggedStop] {
        var reader = LogReader(home: home)
        _ = reader.scan(now: now)
        return reader.stops
    }
}
