import Foundation

/// A short talk with `codex app-server`: start it, ask a few things one after another, and end it.
/// Codex logs in by itself. This program never sees a token.
final class AppServer {
    enum Failure: Error, Equatable {
        case notStarted(String)
        /// It quit or was cut off before it answered.
        case noAnswer
        case refused(code: Int, String)
        /// It answered something this version does not understand.
        case strange(String)

        var text: String {
            switch self {
            case .notStarted(let reason): "could not start: \(reason)"
            case .noAnswer: "no answer"
            case .refused(let code, let reason): "refused (\(code)): \(reason)"
            case .strange(let method): "unexpected answer to \(method)"
            }
        }
    }

    private struct Request<Parameters: Encodable>: Encodable {
        var id: Int?
        var method: String
        var params: Parameters?
    }

    private struct Header: Decodable {
        struct Problem: Decodable {
            var code: Int
            var message: String
        }

        var id: Int?
        var method: String?
        var error: Problem?
    }

    private struct Answer<Result: Decodable>: Decodable { var result: Result }

    private struct Introduction: Encodable {
        struct Client: Encodable {
            var name = "refillme"
            var title = "refiLLMe"
            var version: String
        }

        struct Capabilities: Encodable { var experimentalApi: Bool }

        var clientInfo: Client
        var capabilities: Capabilities
    }

    struct Nothing: Codable { init() {} }

    private let command: Subprocess
    private var lines: AsyncStream<Data>.Iterator
    private var lastID = 0

    private init(_ command: Subprocess) {
        self.command = command
        lines = command.lines.makeAsyncIterator()
    }

    /// Starts Codex, hands the line over and ends Codex again, whatever happens.
    /// `isExperimental` allows methods Codex does not promise to keep.
    static func talk<Result>(
        to codex: CodexCommand, isExperimental: Bool = false, limit: Duration,
        _ body: (AppServer) async throws -> Result
    ) async throws -> Result {
        let command: Subprocess
        do {
            command = try Subprocess(codex.path, ["app-server"], environment: codex.environment, limit: limit)
        } catch {
            throw Failure.notStarted((error as NSError).localizedDescription)
        }
        let server = AppServer(command)
        do {
            let introduction = Introduction(
                clientInfo: .init(version: codex.clientVersion), capabilities: .init(experimentalApi: isExperimental)
            )
            _ = try await server.ask("initialize", introduction, for: Nothing.self)
            try server.write(Request<Nothing>(method: "initialized"))
            let result = try await body(server)
            await command.kill()
            return result
        } catch {
            await command.kill()
            throw error
        }
    }

    func ask<Result: Decodable>(_ method: String, _ parameters: some Encodable, for: Result.Type) async throws -> Result {
        lastID += 1
        do { try write(Request(id: lastID, method: method, params: parameters)) } catch { throw Failure.noAnswer }
        while let line = await lines.next() {
            // Everything else is news about other things, or a question from Codex that is not for us.
            guard let header = try? JSONDecoder().decode(Header.self, from: line), header.id == lastID, header.method == nil
            else { continue }
            if let problem = header.error { throw Failure.refused(code: problem.code, problem.message) }
            guard let answer = try? JSONDecoder().decode(Answer<Result>.self, from: line) else { throw Failure.strange(method) }
            return answer.result
        }
        throw Failure.noAnswer
    }

    private func write(_ request: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        try command.write(encoder.encode(request) + [UInt8(ascii: "\n")])
    }
}
