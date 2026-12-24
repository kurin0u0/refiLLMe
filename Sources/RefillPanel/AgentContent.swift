import RefillCore

/// How one agent is doing, for the setup, the settings and the foot of the panel.
public struct AgentContent: Equatable, Identifiable, Sendable {
    public enum Light: Equatable, Sendable {
        case good
        case bad
        /// Nothing is wrong, but nothing happens either.
        case off
    }

    /// Another tool, and the ways to choose between it and refiLLMe.
    public struct Rival: Equatable, Identifiable, Sendable {
        public var name: String
        public var title: String
        /// How to stop it.
        public var wayOut: String
        public var command: String?
        /// Whether it is still at work cannot be seen from outside, so the user has to say so.
        public var needsWord: Bool

        public var id: String { name }
    }

    public var id: Agent
    public var name: String
    public var light: Light
    /// `Ready`
    public var status: String
    /// A sentence about what to do, or the version when all is well.
    public var detail: String?
    public var rivals: [Rival] = []
    public var isLeftToOther: Bool
    /// Rivals that are there, but switched off according to the user.
    public var harmless: [String]
    /// Whether the user can send a message to try it out.
    public var canBeTested: Bool

    public init(_ agent: Agent, _ health: AgentHealth, _ settings: Settings, _ texts: Texts) {
        id = agent
        name = texts.name(agent)
        isLeftToOther = settings.unmanaged.contains(agent)
        harmless = health.otherTools.map(\.name).filter(settings.harmlessTools.contains)
        canBeTested = !isLeftToOther && health.block(agent, settings) == nil
        switch health.status {
        case .ready(let version):
            (light, status, detail) = (.good, texts(.agentReady), texts(.agentVersion, ["version": version]))
        case .missing:
            (light, status, detail) = (.off, texts(.agentMissing), texts(.agentMissingDetail))
        case .tooOld(let version, let oldest):
            (light, status) = (.bad, texts(.agentTooOld))
            detail = texts(.agentTooOldDetail, ["version": version, "oldest": oldest])
        case .incompatible:
            (light, status, detail) = (.bad, texts(.agentIncompatible), texts(.agentIncompatibleDetail))
        case .unchecked:
            (light, status, detail) = (.bad, texts(.agentUnchecked), texts(.agentUncheckedDetail))
        case .notSupportedYet:
            (light, status, detail) = (.off, texts(.agentNotSupportedYet), nil)
        }
        if isLeftToOther {
            (light, status, detail) = (.off, texts(.agentLeftToOther), nil)
            return
        }
        rivals = health.undecidedTools(agent, settings).map { tool in
            let names = ["tool": tool.name, "agent": texts.name(agent)]
            return switch tool.exit {
            case .command(let line):
                Rival(name: tool.name, title: texts(.rivalTitle, names), wayOut: texts(.rivalByCommand, names), command: line, needsWord: false)
            case .menuBar:
                Rival(name: tool.name, title: texts(.rivalTitle, names), wayOut: texts(.rivalByMenu, names), command: nil, needsWord: true)
            }
        }
        if !rivals.isEmpty {
            (light, status) = (.bad, texts(.agentHasRival))
            // One is known for certain. Whether there are more matters once this one is dealt with.
            if health.status == .unchecked { detail = nil }
        }
    }
}
