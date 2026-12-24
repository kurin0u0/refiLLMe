import Foundation
import RefillCore
import Testing
@testable import RefillPanel

@Suite struct TeaHouseTests {
    private static let ready: [Agent: AgentHealth] = [.codex: AgentHealth(.ready(version: "0.180.0")), .antigravity: AgentHealth(.notSupportedYet)]

    private func content(
        _ records: [Record], hold: Hold? = nil, isSaved: Bool = true, health: [Agent: AgentHealth] = ready, in language: Language = .english,
        change: (inout Settings) -> Void = { _ in }
    ) -> PanelContent {
        PanelContent(snapshot(records, hold: hold, isSaved: isSaved, change: change), health: health, now: noon, texts: language.texts)
    }

    @Test("The sign says what matters most, and the hostess fits in", arguments: [
        ([.sample("a", .waiting)], nil, "1 waiting", .proud, .lineWaiting),
        ([.sample("a", .waiting), .sample("b", .queued)], nil, "2 waiting", .proud, .lineWaiting),
        ([.sample("a", .waiting), .sample("b", .attention, reason: .unclear)], nil, "1 for you to check", .think, .lineAttention),
        ([.sample("a", .attention, reason: .unclear)], .paused, "1 for you to check", .think, .lineAttention),
        ([.sample("a", .waiting)], .paused, "Everything is paused", .sip, .linePaused),
        ([.sample("a", .waiting)], .offline, "1 waiting", .think, .lineHeld),
        ([.sample("a", .waiting)], .lidClosed, "1 waiting", .think, .lineHeld),
        ([.sample("a", .attention, reason: .unclear)], .blocked(.tooOld), "Something needs you", .think, .lineBlocked),
        ([.sample("a", .remindOnly, reason: .weekly)], nil, "Nothing is waiting", .proud, .lineReminders),
        ([.sample("a", .done) { $0.outcome = .continued }], nil, "Nothing is waiting", .sip, .lineIdle),
        ([], .offline, "Nothing is waiting", .sip, .lineIdle),
    ] as [([Record], Hold?, String, TeaHouse.Host, Texts.Key)])
    func sign(records: [Record], hold: Hold?, headline: String, host: TeaHouse.Host, line: Texts.Key) throws {
        let content = content(records, hold: hold)
        #expect(content.headline == headline)
        #expect(content.teaHouse?.host == host)
        #expect(content.teaHouse?.line == Language.english.texts(line))
    }

    @Test("Before the setup, without a disk to save on, and without an agent")
    func exceptions() {
        let new = content([]) { $0.setUpAt = nil }
        #expect(new.headline == "Not set up yet")
        #expect(new.teaHouse?.host == .proud)
        let unsaved = content([.sample("a", .waiting)], isSaved: false)
        #expect(unsaved.headline == "Something needs you")
        #expect(unsaved.teaHouse?.host == .think)
        let alone = content([], health: [.codex: AgentHealth(.missing)])
        #expect(alone.headline == "Nothing is waiting")
        #expect(alone.teaHouse?.line == Language.english.texts(.lineNobody))
    }

    @Test("An agent without quota is sleepy, and its glass fills up until the reset", arguments: [
        ([], .happy, .full),
        // Stopped ten minutes ago, resets in an hour.
        ([.sample("a", .waiting)], .sleepy, .filling(1.0 / 7)),
        ([.sample("late", .waiting, resetsIn: 9000), .sample("soon", .waiting, resetsIn: 600)], .sleepy, .filling(0.5)),
        ([.sample("a", .waiting, resetsIn: -60)], .happy, .full),
        ([.sample("a", .remindOnly, reason: .weekly, window: .weekly)], .sleepy, .empty),
        ([.sample("a", .remindOnly, reason: .weekly, window: .weekly, resetsIn: 60), .sample("b", .waiting)], .sleepy, .filling(1.0 / 7)),
        ([.sample("a", .remindOnly, reason: .weekly, window: .weekly, resetsIn: -60)], .happy, .full),
        ([.sample("a", .waiting), .sample("b", .attention, reason: .unclear)], .think, .marked),
    ] as [([Record], TeaHouse.Guest.Mood, TeaHouse.Glass)])
    func guest(records: [Record], mood: TeaHouse.Guest.Mood, glass: TeaHouse.Glass) throws {
        let guest = try #require(content(records).teaHouse?.guests.first)
        #expect(guest.id == .codex)
        #expect(guest.mood == mood)
        #expect(guest.glass == glass)
    }

    @Test("Nothing is poured for an agent that refiLLMe does nothing for", arguments: [
        AgentHealth(.notSupportedYet), AgentHealth(.missing), AgentHealth(.incompatible), nil,
    ])
    func noGlass(health: AgentHealth?) throws {
        let guests = try #require(content([], health: health.map { [.antigravity: $0] } ?? [:]).teaHouse?.guests)
        #expect(guests.map(\.id) == [.codex, .antigravity])
        #expect(guests[1].mood == .think)
        #expect(guests[1].glass == nil)
        #expect(content([]) { $0.unmanaged = [.codex] }.teaHouse?.guests[0].glass == nil)
    }

    @Test("Every slip has a glass of its own")
    func slips() {
        let content = content([
            .sample("a", .waiting), .sample("b", .attention, reason: .unclear), .sample("c", .remindOnly, reason: .fullAccess),
            .sample("d", .remindOnly, reason: .weekly, resetsIn: -60), .sample("e", .waiting, resetsIn: -900),
        ])
        #expect(content.waiting.map(\.glass) == [.full, .filling(1.0 / 7)])
        #expect(content.attention.map(\.glass) == [.marked])
        #expect(content.reminders.map(\.glass) == [.empty, .full])
    }

    @Test("Without the characters, the sign stays")
    func hidden() {
        let content = content([.sample("a", .waiting)]) { $0.showsCharacters = false }
        #expect(content.teaHouse == nil)
        #expect(content.headline == "1 waiting")
        #expect(content.waiting[0].glass == .filling(1.0 / 7))
    }

    @Test("There is a picture for every mood, and together they stay small")
    func pictures() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
        func names(_ folder: String) throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: resources.appendingPathComponent(folder).path))
        }
        let guests = Agent.allCases.flatMap { agent in TeaHouse.Guest.Mood.allCases.map { TeaHouse.Guest(id: agent, mood: $0).picture } }
        let expected = Set((TeaHouse.Host.allCases.map(\.picture) + guests).map { $0 + ".webp" })
        #expect(try names("Characters") == expected.union(["LICENSE.md"]))
        let size = try ["Characters", "TeaHouse"].flatMap { folder in
            try names(folder).map { try Data(contentsOf: resources.appendingPathComponent(folder).appendingPathComponent($0)).count }
        }
        #expect(size.reduce(0, +) < 2_000_000)
    }
}
