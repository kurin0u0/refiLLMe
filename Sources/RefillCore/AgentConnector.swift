import Foundation

/// How the rest of the app talks to Codex, and later to Antigravity.
/// Every question gets an answer: a connector reports trouble, it does not throw.
public protocol AgentConnector: Sendable {
    var agent: Agent { get }

    /// Stops and new turns as they appear. First those already there, then `caughtUp`.
    var events: AsyncStream<Event> { get }

    func quota() async -> QuotaAnswer

    /// Whether the conversation has a turn newer than the one that stopped.
    func movedOn(_ conversation: String, from turn: String, since: Date) async -> MovedOnAnswer

    /// Puts one message in the agent's own queue for this conversation, unless it is no longer wanted
    /// by the time everything is ready.
    func send(_ text: String, to conversation: String, ifWanted: @Sendable () async -> Bool) async -> SendResult

    /// Looks for a message of ours that is still in the queue.
    func findQueued(in conversation: String) async -> QueueAnswer

    /// Takes our message out of the queue again.
    func withdraw(_ item: String?, from conversation: String) async -> WithdrawResult

    /// Opens the conversation so that it notices its queue.
    func wake(_ conversation: String, quietly: Bool) async

    // For the test the user can run.

    /// Conversations with nothing to do, the last used one first.
    func idleConversations() async -> [Conversation]

    func lastTurn(of conversation: String) async -> LastTurn
}
