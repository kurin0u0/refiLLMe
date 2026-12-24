import AppKit
import RefillCore
import RefillPanel
import RefillRuntime
import SwiftUI

/// Draws the interface with made-up conversations, so that it can be looked at without a Mac.
@MainActor
enum Gallery {
    static func draw(to folder: URL) async {
        for language in ["en", "zh-Hans"] {
            let panels = await self.panels([(waiting(in: language), language, .aqua), (busy(in: language), language, .darkAqua)])
            save(join(panels), to: folder.appending(path: "panels-\(language).png"))
        }
        let quiet = await self.panels([
            (Runner.Snapshot(settings: chosen), "zh-Hans", .aqua), (paused(in: "en"), "en", .darkAqua), (plain(in: "zh-Hans"), "zh-Hans", .aqua),
        ])
        save(join([icons()] + quiet), to: folder.appending(path: "quiet.png"))

        let first = AppModel(texts: Texts(language: "zh-Hans"), health: crowded)
        // The second one as on a small screen.
        var windows = [await picture(of: SetupView(model: first) {}, .aqua), await picture(of: SetupView(model: first, highest: 560) {}, .aqua)]
        for (language, appearance) in [("zh-Hans", NSAppearance.Name.aqua), ("en", .darkAqua)] {
            let model = AppModel(texts: Texts(language: language), snapshot: Runner.Snapshot(settings: chosen), health: healthy)
            windows.append(await picture(of: SettingsView(model: model), appearance))
        }
        save(join(windows), to: folder.appending(path: "windows.png"))
        save(join(await tests()), to: folder.appending(path: "tests.png"))
    }

    private static func panels(_ pages: [(Runner.Snapshot, String, NSAppearance.Name)]) async -> [NSBitmapImageRep] {
        var pictures: [NSBitmapImageRep] = []
        for (snapshot, language, appearance) in pages {
            let texts = Texts(language: language)
            let content = PanelContent(snapshot, health: healthy, now: Date(), texts: texts)
            pictures.append(await picture(of: PanelBody(content: content, texts: texts) { _ in }, appearance))
        }
        return pictures
    }

    /// The sheet of the test button, from the first look to the result.
    private static func tests() async -> [NSBitmapImageRep] {
        let titles = ["zh-Hans": ["修复支付回调", "写周报脚本"], "en": ["Fix the payment callback", "Weekly report script"]]
        let steps: [(String, NSAppearance.Name, ConnectionTest.Progress?)] = [
            ("zh-Hans", .aqua, nil), ("zh-Hans", .aqua, .at(.start)), ("zh-Hans", .aqua, .passed(after: 8.4)),
            ("en", .darkAqua, .stuck(at: .start, .notStarted(isTakenBack: true))),
        ]
        var pictures: [NSBitmapImageRep] = []
        for (language, appearance, progress) in steps {
            let conversations = (titles[language] ?? []).enumerated().map { index, title in
                Conversation(id: String(index), title: title, lastUsed: Date() - Double(index + 1) * 4000)
            }
            let run = TestRun(.codex, conversations: conversations, progress: progress)
            pictures.append(await picture(of: TestView(run: run, texts: Texts(language: language)) {}, appearance))
        }
        return pictures
    }

    private static func save(_ picture: NSBitmapImageRep, to file: URL) {
        try? picture.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// Shows a view in a window of its own for a moment, because some controls only draw themselves there.
    static func picture(of view: some View, _ appearance: NSAppearance.Name) async -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 340, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(300))
        window.setContentSize(host.fittingSize)
        try? await Task.sleep(for: .milliseconds(300))
        let picture = bitmap(host.bounds.size)
        host.cacheDisplay(in: host.bounds, to: picture)
        window.close()
        return picture
    }

    private static func icons() -> NSBitmapImageRep {
        let picture = bitmap(NSSize(width: 96, height: 300))
        draw(on: picture) {
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 96, height: 300).fill()
            for (index, icon) in [PanelContent.Icon.idle, .waiting, .attention].enumerated() {
                let y = 300 - CGFloat(index + 1) * 96
                MenuBarIcon.image(icon, size: 72).draw(in: NSRect(x: 0, y: y, width: 72, height: 72))
                MenuBarIcon.image(icon).draw(in: NSRect(x: 76, y: y, width: 18, height: 18))
            }
        }
        return picture
    }

    private static func join(_ pictures: [NSBitmapImageRep]) -> NSBitmapImageRep {
        let gap: CGFloat = 24
        let height = (pictures.map(\.size.height).max() ?? 0) + 2 * gap
        let joined = bitmap(NSSize(width: pictures.reduce(gap) { $0 + $1.size.width + gap }, height: height))
        draw(on: joined) {
            NSColor(white: 0.75, alpha: 1).setFill()
            NSRect(origin: .zero, size: joined.size).fill()
            var x = gap
            for picture in pictures {
                picture.draw(in: NSRect(origin: NSPoint(x: x, y: height - gap - picture.size.height), size: picture.size))
                x += picture.size.width + gap
            }
        }
        return joined
    }

    private static func bitmap(_ size: NSSize) -> NSBitmapImageRep {
        let scale: CGFloat = 2
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        bitmap.size = size
        return bitmap
    }

    private static func draw(on bitmap: NSBitmapImageRep, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Made-up conversations

    static let healthy: [Agent: AgentHealth] = [.codex: AgentHealth(.ready(version: "0.180.0")), .antigravity: AgentHealth(.notSupportedYet)]
    static let crowded: [Agent: AgentHealth] = [
        .codex: AgentHealth(.ready(version: "0.180.0"), otherTools: [
            OtherTool(name: "codex_auto_resume.py", exit: .command("python3 ~/.codex/auto-resume/codex_auto_resume.py uninstall")),
        ]),
        .antigravity: AgentHealth(.notSupportedYet),
    ]

    private static var chosen: RefillCore.Settings {
        var settings = RefillCore.Settings()
        settings.setUpAt = Date() - 86400
        settings.fullAccess = .remindOnly
        return settings
    }

    static func busy(in language: String) -> Runner.Snapshot {
        let isChinese = language.hasPrefix("zh")
        func record(
            _ turn: String, _ chinese: String, _ english: String, _ phase: Phase, resetsIn: TimeInterval,
            change: (inout Record) -> Void = { _ in }
        ) -> Record {
            let stop = QuotaStop(
                id: StopID(agent: .codex, turn: turn), conversation: "made-up-" + turn, title: isChinese ? chinese : english,
                stoppedAt: Date() - 3600, window: .fiveHour, resetsAt: Date() + resetsIn, access: .limited
            )
            var record = Record(stop: stop, phase: phase, since: Date() - 3600, due: phase == .waiting ? stop.resetsAt + 60 : nil)
            change(&record)
            return record
        }
        var state = RefillCore.State()
        state.records = [
            record("1", "修复支付回调", "Fix the payment callback", .attention, resetsIn: -900) { $0.reason = .unclear },
            record("2", "重构登录页", "Refactor the login page", .waiting, resetsIn: 72 * 60),
            record("3", "整理实验数据", "Sort the lab data and draw all the charts again", .waiting, resetsIn: 97 * 60) {
                $0.stop.resetIsEstimate = true
                $0.stop.access = .full
            },
            record("4", "写周报脚本", "Weekly report script", .remindOnly, resetsIn: 3 * 86400) {
                $0.stop.window = .weekly
                $0.reason = .weekly
            },
            record("5", "迁移旧数据库", "Migrate the old database", .remindOnly, resetsIn: 72 * 60) { $0.reason = .unknownOrigin },
            record("6", "修复测试", "Fix the tests", .done, resetsIn: -9000) {
                $0.outcome = .continued
                $0.since = Date() - 8000
            },
            record("7", "翻译文档", "Translate the docs", .done, resetsIn: -9000) {
                $0.outcome = .continuedByUser
                $0.since = Date() - 90000
            },
        ]
        return Runner.Snapshot(state: state, settings: chosen)
    }

    /// An ordinary day, without anything that needs the user.
    static func waiting(in language: String) -> Runner.Snapshot {
        var snapshot = busy(in: language)
        snapshot.state.records.removeAll { $0.phase == .attention || $0.reason == .unknownOrigin }
        return snapshot
    }

    /// Without the characters.
    static func plain(in language: String) -> Runner.Snapshot {
        var snapshot = waiting(in: language)
        snapshot.settings.showsCharacters = false
        return snapshot
    }

    static func paused(in language: String) -> Runner.Snapshot {
        var snapshot = waiting(in: language)
        snapshot.state.records.removeAll { $0.phase == .remindOnly }
        snapshot.state.isPaused = true
        snapshot.holds = [.codex: .paused]
        return snapshot
    }
}
