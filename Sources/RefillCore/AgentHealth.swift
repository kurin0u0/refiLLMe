/// Another program that continues conversations by itself. Two of them at work would send two messages.
public struct OtherTool: Equatable, Hashable, Identifiable, Sendable {
    /// How the user gets rid of it. refiLLMe only says so, and never stops it or touches its files.
    public enum Exit: Equatable, Hashable, Sendable {
        /// An app with an icon in the menu bar. Part of what it does can be switched off, which nobody else can see.
        case menuBar
        /// A line for Terminal.
        case command(String)
    }

    public var name: String
    public var exit: Exit

    public var id: String { name }

    public init(name: String, exit: Exit) {
        self.name = name
        self.exit = exit
    }
}

/// What an agent looks like on this Mac.
public struct AgentHealth: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case ready(version: String)
        case missing
        case tooOld(version: String, oldest: String)
        /// It is there, but works in a way we do not understand.
        case incompatible
        /// It works, but nobody can tell whether another tool continues conversations as well.
        case unchecked
        /// It is there, but refiLLMe has yet to learn how to handle it.
        case notSupportedYet
    }

    public var status: Status
    public var otherTools: [OtherTool]

    public init(_ status: Status, otherTools: [OtherTool] = []) {
        self.status = status
        self.otherTools = otherTools
    }

    /// Other tools the user still has to decide about.
    public func undecidedTools(_ agent: Agent, _ settings: Settings) -> [OtherTool] {
        otherTools.filter { !settings.unmanaged.contains(agent) && !settings.harmlessTools.contains($0.name) }
    }

    /// Why nothing may be sent to this agent now. To one that is left to another tool, nothing is sent anyway.
    public func block(_ agent: Agent, _ settings: Settings) -> Block? {
        guard !settings.unmanaged.contains(agent) else { return nil }
        if let tool = undecidedTools(agent, settings).first { return .otherTool(tool.name) }
        return switch status {
        case .ready: nil
        case .missing, .notSupportedYet: .missing
        case .tooOld: .tooOld
        case .incompatible: .incompatible
        case .unchecked: .unchecked
        }
    }
}
