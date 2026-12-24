import CodexAgent
import Foundation
import RefillCore
import RefillRuntime

/// The whole chain without an interface, for the end-to-end tests. Nothing it prints has names or anything from a conversation.
struct RunCommand {
    var stateFolder: URL
    var codex: String
    var opener: Opener?
    /// How many times faster than in real use the engine waits.
    var speed = 1.0
    var interval = 1.0

    init?(_ options: Options) {
        guard let state = options["state"], let codex = options["codex"] else { return nil }
        stateFolder = URL(fileURLWithPath: state)
        self.codex = codex
        opener = Opener(command: options["open"])
        speed = options["speed"].flatMap(Double.init) ?? 1
        interval = options["interval"].flatMap(Double.init) ?? 1
    }

    /// Runs until it is told to stop, and prints every change as one line of JSON.
    func run() async throws {
        let store = try Store(folder: stateFolder)
        let lock = try store.lock()
        defer { withExtendedLifetime(lock) {} }
        let connector = connector { Self.print(["opened": $0.absoluteString, "background": $1]) }
        let runner = try runner(store, connector, .init(
            message: { _ in ContinueMessage.english },
            notify: { Self.print(["notice": String(describing: $0.kind), "conversation": $0.stop.conversation]) },
            changed: { Self.print(["records": $0.state.records.map(Self.describe)]) }
        ))

        let (signals, signalled) = AsyncStream.makeStream(of: Void.self)
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        source.setEventHandler { signalled.yield() }
        source.resume()

        await runner.start()
        let following = Task { await connector.follow() }
        Self.print(["running": true])
        for await _ in signals { break }
        let leftover = await runner.prepareToQuit(within: .seconds(20))
        Self.print(["quit": leftover == nil])
        following.cancel()
        await runner.stop()
    }

    /// Goes through the list like the test button, so that nothing else can send to the conversation at the same time.
    /// The logs are not followed, which means that nothing is continued meanwhile.
    func test(_ test: ConnectionTest, in conversation: String) async throws {
        let store = try Store(folder: stateFolder)
        let lock = try store.lock()
        defer { withExtendedLifetime(lock) {} }
        let runner = try runner(store, connector { url, _ in Swift.print("opened \(url.absoluteString)") }, .init(message: { _ in "" }))
        await runner.start()
        await runner.test(ContinueMessage.englishTest, in: conversation, of: .codex, with: test) { Swift.print("\($0)") }
        await runner.stop()
    }

    private func connector(opened: @escaping @Sendable (URL, _ inBackground: Bool) -> Void) -> CodexConnector {
        let command = CodexCommand(path: codex)
        var options = CodexConnector.Options()
        options.interval = .seconds(interval)
        return CodexConnector(home: CodexHome(), codex: { command }, open: { [opener] url, inBackground in
            opened(url, inBackground)
            opener?.open(url, isInBackground: inBackground)
        }, options: options)
    }

    private func runner(_ store: Store, _ connector: CodexConnector, _ hooks: Runner.Hooks) throws -> Runner {
        Runner(contents: try store.load(now: Date()), store: store, connectors: [connector], hooks: hooks, timing: timing)
    }

    private var timing: Timing {
        var timing = Timing()
        timing.afterReset /= speed
        timing.askAgain /= speed
        timing.beforeLooking /= speed
        // Codex looks at its queue every 10 seconds, however fast we are.
        timing.beforeQuietWake = max(timing.beforeQuietWake / speed, 12)
        timing.afterWake = max(timing.afterWake / speed, 5)
        timing.retry /= speed
        timing.turnedAway /= speed
        return timing
    }

    private static func describe(_ record: Record) -> [String: Any] {
        var fields: [String: Any] = [
            "conversation": record.stop.conversation, "turn": record.stop.id.turn,
            "phase": record.phase.rawValue, "access": record.stop.access.rawValue, "window": record.stop.window.rawValue,
            "resetsAt": record.stop.resetsAt.timeIntervalSince1970, "stoppedAt": record.stop.stoppedAt.timeIntervalSince1970,
        ]
        fields["reason"] = record.reason?.rawValue
        fields["outcome"] = record.outcome?.rawValue
        fields["item"] = record.queueItem
        return fields
    }

    private static func print(_ fields: [String: Any]) {
        var fields = fields
        fields["at"] = Date().timeIntervalSince1970
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) else { return }
        try? FileHandle.standardOutput.write(contentsOf: data + [UInt8(ascii: "\n")])
    }
}
