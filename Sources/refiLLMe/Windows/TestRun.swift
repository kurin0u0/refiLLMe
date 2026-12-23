import Observation
import RefillCore
import RefillRuntime

/// One use of the test button, from the choice of a conversation to the result.
@MainActor
@Observable
final class TestRun {
    let agent: Agent
    let conversations: [Conversation]
    private(set) var progress: ConnectionTest.Progress?
    private(set) var isRunning = false

    @ObservationIgnored private var isWanted = true
    @ObservationIgnored private let send: Sender

    /// Does the test and tells how it goes, until the closure says that it is no longer wanted.
    typealias Sender = @Sendable (
        Conversation, _ isWanted: @escaping @Sendable () async -> Bool, _ report: @escaping @Sendable (ConnectionTest.Progress) -> Void
    ) async -> Void

    init(_ agent: Agent, conversations: [Conversation], progress: ConnectionTest.Progress? = nil, send: @escaping Sender = { _, _, _ in }) {
        self.agent = agent
        self.conversations = conversations
        self.progress = progress
        self.send = send
        if case .at = progress { isRunning = true }
    }

    func start(in conversation: Conversation) {
        guard !isRunning else { return }
        isRunning = true
        isWanted = true
        // A stream, so that the steps are shown in order.
        let (steps, reached) = AsyncStream.makeStream(of: ConnectionTest.Progress.self)
        Task { [send] in
            await send(conversation, { [weak self] in await self?.isWanted ?? false }) { reached.yield($0) }
            reached.finish()
        }
        Task {
            for await step in steps { progress = step }
            isRunning = false
        }
    }

    /// Takes the message back if it still waits. Over once `isRunning` is false.
    func cancel() { isWanted = false }

    /// The message is out, and may do something while refiLLMe is closed.
    var mayStillRun: Bool {
        switch progress {
        case .at(.send), .at(.start), .stuck(_, .notStarted(isTakenBack: false)): true
        default: false
        }
    }
}
