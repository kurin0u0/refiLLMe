import Foundation
import RefillCore

/// Goes through everything refiLLMe needs from Codex, without sending a message or using up any quota.
/// Codex changes often, and it is better to hear of trouble now than when a conversation has to be continued.
enum SelfCheck {
    enum Verdict: Equatable, Sendable {
        case fine
        case broken(String)
        /// No answer, which says nothing about whether it works.
        case unsure(String)
    }

    /// A log to try our reading on.
    struct Sample: Equatable, Sendable {
        var conversation: String
        /// The version of Codex that began it.
        var writer: String?
        /// We have found a turn in it.
        var isUnderstood: Bool

        /// Not every log is opened: most of those a new version writes are among the last ones.
        private static let looks = 10

        /// The newest log that this version of Codex has begun, or else the newest of all.
        init?(home: CodexHome, version: CodexVersion, now: Date) {
            let logs = SessionFiles.changed(since: now - LogReader.memory, in: home.sessions)
                .sorted { ($0.value.modified, $0.key) > ($1.value.modified, $1.key) }
                .prefix(Self.looks)
                .map { (path: $0.key, head: try? ConversationLog.head(path: $0.key)) }
            guard let log = logs.first(where: { $0.head?.version == version.description }) ?? logs.first else { return nil }
            conversation = log.head?.id ?? String(log.path.dropLast(".jsonl".count).suffix(36))
            writer = log.head?.version
            isUnderstood = log.head != nil && (try? ConversationLog(path: log.path))?.last != nil
        }
    }

    /// Nobody has this conversation, so asking about it cannot do anything.
    private static let nobody = "00000000-0000-4000-8000-000000000000"

    static func run(_ codex: CodexCommand, sample: Sample?, limit: Duration = .seconds(20)) async -> Verdict {
        switch await Command.run(codex.path, ["queue", "--help"], environment: codex.environment, limit: limit) {
        case .ended(0, let help, _) where help.contains("--thread") && help.contains("--message"): break
        case .ended: return .broken("codex queue has changed")
        case .cutShort, .notStarted: return .unsure("codex queue does not run")
        }
        do {
            return try await AppServer.talk(to: codex, isExperimental: true, limit: limit) { server in
                if let limits = try await server.known("account/rateLimits/read", AppServer.Nothing(), for: RateLimits.self),
                   limits.isStrange {
                    return .broken("unexpected answer to account/rateLimits/read")
                }
                let conversation = sample?.conversation ?? nobody
                let turns = try await server.known("thread/turns/list", TurnList.Question(threadId: conversation), for: TurnList.self)
                switch turns?.last {
                case .unreadable: return .broken("unexpected answer to thread/turns/list")
                case .turn(_, let state) where state != .running && sample?.isUnderstood == false: return .broken("the logs have changed")
                case .turn, .none?, nil: break
                }
                _ = try await server.known("thread/queue/list", QueueList.Question(threadId: conversation), for: QueueList.self)
                _ = try await server.known(
                    "thread/queue/delete", QueueDeletion.Question(threadId: nobody, queuedSubmissionId: nobody), for: QueueDeletion.self
                )
                return .fine
            }
        } catch let failure as AppServer.Failure {
            return switch failure {
            case .refused, .strange: .broken(failure.text)
            case .noAnswer, .notStarted: .unsure(failure.text)
            }
        } catch {
            return .unsure((error as NSError).localizedDescription)
        }
    }
}

private extension AppServer {
    /// Nil when Codex knows the question but has no answer: there is no such conversation, or nobody is logged in.
    func known<Result: Decodable>(_ method: String, _ parameters: some Encodable, for type: Result.Type) async throws -> Result? {
        do {
            return try await ask(method, parameters, for: type)
        } catch Failure.refused(let code, let reason) where code != -32601 && code != -32602 && !reason.hasPrefix("Invalid request") {
            return nil
        }
    }
}
