import Foundation
import RefillCore

/// The few kinds of log line that matter here.
enum LineKind {
    case turnStarted
    case turnCompleted
    case turnAborted
    case tokenCount
    case turnContext

    /// Told from the first bytes, without parsing. The order of the keys has been stable, but white space is allowed.
    init?(head: [UInt8]) {
        guard let type = Self.value(of: "type", in: head[...]) else { return nil }
        if type.elementsEqual("turn_context".utf8) {
            self = .turnContext
            return
        }
        guard type.elementsEqual("event_msg".utf8),
              let payload = Self.end(of: "\"payload\"", in: head[...]),
              let event = Self.value(of: "type", in: head[payload...])
        else { return nil }
        switch String(decoding: event, as: UTF8.self) {
        case "task_started", "turn_started": self = .turnStarted
        case "task_complete", "turn_complete": self = .turnCompleted
        case "turn_aborted": self = .turnAborted
        case "token_count": self = .tokenCount
        default: return nil
        }
    }

    private static func value(of key: String, in bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        let quote = UInt8(ascii: "\"")
        let space = UInt8(ascii: " ")
        guard let name = end(of: "\"\(key)\"", in: bytes) else { return nil }
        var rest = bytes[name...].drop { $0 == space }
        guard rest.first == UInt8(ascii: ":") else { return nil }
        rest = rest.dropFirst().drop { $0 == space }
        guard rest.first == quote else { return nil }
        rest = rest.dropFirst()
        guard let end = rest.firstIndex(of: quote) else { return nil }
        return rest[..<end]
    }

    /// Where the first occurrence of a text ends.
    private static func end(of text: String, in bytes: ArraySlice<UInt8>) -> Int? {
        let wanted = Array(text.utf8)
        var start = bytes.startIndex
        while start + wanted.count <= bytes.endIndex {
            guard let next = bytes[start...].firstIndex(of: wanted[0]), next + wanted.count <= bytes.endIndex else { return nil }
            if bytes[next..<(next + wanted.count)].elementsEqual(wanted) { return next + wanted.count }
            start = next + 1
        }
        return nil
    }
}

/// One quota window as Codex reports it. The two are told apart by their length, not by their place:
/// plans without a five-hour limit report the weekly one first.
struct LimitWindow: Equatable, Sendable {
    /// Missing when Codex does not say.
    var minutes: Int?
    var usedPercent: Double
    var resetsAt: Date

    var isFull: Bool { usedPercent >= 100 }
}

/// A turn as a log shows it, as far as it has got.
struct TurnMark: Equatable, Sendable {
    enum End: Equatable, Sendable {
        case running
        case completed
        case outOfQuota
        case failed(String)
        case aborted
    }

    var id: String
    /// The turn of the main conversation this one works for. The same as `id` in a main conversation.
    var rootID: String
    var end: End
    var startedAt: Date
    /// To the second. Stays the same when a branch copies the history of another conversation.
    var endedAt: Date?
    /// When the line was written. More exact, but a copy has the time of the copying.
    var writtenAt: Date
    var starter: NewTurn.Starter = .unknown

    /// A branch starts with a copy of another conversation's turns. Those ended before its log began.
    func isCopied(into head: SessionHead) -> Bool {
        guard let endedAt else { return false }
        return endedAt.timeIntervalSince1970 < head.createdAt.timeIntervalSince1970.rounded(.down)
    }

    /// The line that ends a turn does not always say how it began.
    mutating func takeBeginning(from earlier: TurnMark) {
        startedAt = earlier.startedAt
        if starter == .unknown { starter = earlier.starter }
    }
}

// MARK: - Parsing

private struct Line<Payload: Decodable>: Decodable {
    var timestamp: String?
    var payload: Payload
}

struct TurnPayload: Decodable {
    struct Problem: Decodable {
        var kind: String?

        enum CodingKeys: String, CodingKey { case kind = "codex_error_info" }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            // Some kinds are objects such as {"http_connection_failed": {…}}. Their name is not needed.
            kind = try? values.decodeIfPresent(String.self, forKey: .kind)
        }
    }

    struct Attribution: Decodable {
        var turn_trigger: String?
    }

    var turn_id: String?
    var root_turn_id: String?
    var started_at: Double?
    var completed_at: Double?
    var error: Problem?
    var turn_attribution: Attribution?
}

struct ContextPayload: Decodable {
    struct Typed: Decodable { var type: String? }

    /// What `permission_profile` says. Versions from 0.150 write it next to the sandbox, versions from 0.170 instead of it.
    enum Profile: Equatable {
        /// No sandbox at all.
        case disabled
        /// Codex builds the sandbox from a list of files and folders, which the old sandbox field sums up.
        case restricted
        /// Codex builds the sandbox, but every file stays open.
        case allFiles
        /// Someone else's sandbox (`external`), so we cannot see how much it opens, or a kind or a shape we do not know.
        case unknown
    }

    var turn_id: String?
    var sandbox_policy: Typed?
    /// nil only when the field is left out, as versions before 0.150 do. There but null or of another shape is `.unknown`.
    var permission_profile: Profile?
    var approval_policy: Approval?

    private enum CodingKeys: String, CodingKey { case turn_id, sandbox_policy, permission_profile, approval_policy }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        turn_id = try values.decodeIfPresent(String.self, forKey: .turn_id)
        sandbox_policy = try values.decodeIfPresent(Typed.self, forKey: .sandbox_policy)
        approval_policy = try values.decodeIfPresent(Approval.self, forKey: .approval_policy)
        // Not decodeIfPresent: it cannot tell a field that is left out from one that is null.
        permission_profile = values.contains(.permission_profile)
            ? (try? values.decode(ProfileFields.self, forKey: .permission_profile))?.profile ?? .unknown
            : nil
    }

    /// Only the parts that tell how much is open.
    private struct ProfileFields: Decodable {
        var type: String?
        var file_system: Typed?

        var profile: Profile {
            switch (type, file_system?.type) {
            case ("disabled", _): .disabled
            case ("managed", "restricted"): .restricted
            case ("managed", "unrestricted"): .allFiles
            default: .unknown
            }
        }
    }

    /// When Codex asks the user first: a word, or one switch for each kind of question.
    struct Approval: Decodable, Equatable {
        /// Something new may let more through than we think.
        var isKnown: Bool

        init(from decoder: any Decoder) throws {
            struct Detailed: Decodable { var granular: [String: Bool] }
            if let word = try? decoder.singleValueContainer().decode(String.self) {
                isKnown = ["untrusted", "on-failure", "on-request", "never"].contains(word)
            } else {
                isKnown = (try? Detailed(from: decoder))?.granular.isEmpty == false
            }
        }
    }

    var access: Access {
        // First of all, because a word we do not know means that Codex has changed. Then nothing here is certain.
        guard approval_policy?.isKnown == true else { return .unreadable }
        switch permission_profile {
        case .disabled, .allFiles: return .full
        // Before the sandbox: a kind we cannot see into may open more than the sandbox says.
        case .unknown: return .unreadable
        // Versions from 0.170 no longer write the sandbox, so their ordinary conversations end up unreadable: remind only.
        case .restricted, nil: break
        }
        switch sandbox_policy?.type {
        case "danger-full-access": return .full
        case "read-only", "workspace-write": return .limited
        default: return .unreadable
        }
    }
}

struct TokenPayload: Decodable {
    struct Limits: Decodable {
        var limit_id: String?
        var primary: Window?
        var secondary: Window?
    }

    struct Window: Decodable {
        var used_percent: Double?
        var window_minutes: Int?
        var resets_at: Double?
    }

    var rate_limits: Limits?

    /// Empty when the line only says that some other limit exists.
    var windows: [LimitWindow] {
        [rate_limits?.primary, rate_limits?.secondary].compactMap { window in
            guard let window, let resetsAt = window.resets_at, resetsAt > 0 else { return nil }
            return LimitWindow(
                minutes: window.window_minutes,
                usedPercent: window.used_percent ?? 0,
                resetsAt: Date(timeIntervalSince1970: resetsAt)
            )
        }
    }
}

enum LogParser {
    static func turn(_ data: Data, kind: LineKind) -> TurnMark? {
        guard let line = try? JSONDecoder().decode(Line<TurnPayload>.self, from: data),
              let id = line.payload.turn_id
        else { return nil }
        let payload = line.payload
        let written = line.timestamp.flatMap(date)
        let ended = payload.completed_at.map(Date.init(timeIntervalSince1970:)) ?? written
        let end: TurnMark.End
        switch kind {
        case .turnStarted: end = .running
        case .turnAborted: end = .aborted
        default:
            if let problem = payload.error {
                end = problem.kind == "usage_limit_exceeded" ? .outOfQuota : .failed(problem.kind ?? "other")
            } else {
                end = .completed
            }
        }
        var mark = TurnMark(
            id: id,
            rootID: payload.root_turn_id ?? id,
            end: end,
            startedAt: payload.started_at.map(Date.init(timeIntervalSince1970:)) ?? written ?? .distantPast,
            endedAt: end == .running ? nil : ended,
            writtenAt: written ?? ended ?? .distantPast
        )
        if let attribution = payload.turn_attribution { mark.starter = starter(attribution) }
        return mark
    }

    static func starter(_ attribution: TurnPayload.Attribution) -> NewTurn.Starter {
        // Without a trigger the user typed it, but only versions that write the field at all can tell.
        switch attribution.turn_trigger {
        case nil: .user
        case "queue": .queue
        default: .unknown
        }
    }

    static func windows(_ data: Data) -> [LimitWindow] {
        (try? JSONDecoder().decode(Line<TokenPayload>.self, from: data))?.payload.windows ?? []
    }

    /// Which turn it is about, when it says so, and what that turn may do.
    static func context(_ data: Data) -> (turn: String?, access: Access) {
        let payload = (try? JSONDecoder().decode(Line<ContextPayload>.self, from: data))?.payload
        return (payload?.turn_id, payload?.access ?? .unreadable)
    }

    /// `2026-12-23T17:13:02.845Z`
    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
