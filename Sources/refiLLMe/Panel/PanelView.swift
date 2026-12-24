import AppKit
import RefillCore
import RefillPanel
import SwiftUI

/// What opens under the icon. Counts down while it is open.
struct PanelView: View {
    let model: AppModel
    let close: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let content = PanelContent(model.snapshot, health: model.health, now: context.date, texts: model.texts)
            PanelBody(content: content, texts: model.texts, highest: AppWindow.highestContent) { act($0) }
        }
    }

    private func act(_ action: PanelBody.Action) {
        switch action {
        case .press(let button, let row):
            if button == .open { close() }
            model.press(button, row.id, row.conversation)
        case .dismiss(let row):
            model.send(.skip(row.id))
        case .setPaused(let isPaused):
            model.send(.setPaused(isPaused))
        case .settings:
            close()
            model.showSettings()
        case .quit:
            close()
            NSApp.terminate(nil)
        }
    }
}

struct PanelBody: View {
    enum Action {
        case press(RowButton, PanelContent.Row)
        case dismiss(PanelContent.Row)
        case setPaused(Bool)
        /// Or the setup, as long as that is not done.
        case settings
        case quit
    }

    let content: PanelContent
    let texts: Texts
    /// What fits on the screen. The list scrolls when it would get higher than that.
    var highest = CGFloat.infinity
    let act: (Action) -> Void

    @SwiftUI.State private var headHeight: CGFloat = 0
    @SwiftUI.State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if let house = content.teaHouse { TeaHouseView(house: house) }
                SignView(content: content, texts: texts, act: act)
                if let banner = content.banner { BannerView(banner: banner, act: act) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight = $0 }
            list
            FootView(agents: content.agents, texts: texts, act: act)
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Palette.ink)
        .background(Palette.panel)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if content.isEmpty { empty }
                ForEach(sections) { SectionView(section: $0, texts: texts, act: act) }
            }
            .padding(EdgeInsets(top: 11, leading: 13, bottom: 12, trailing: 13))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        }
        .frame(height: min(listHeight, highestList))
        .scrollBounceBehavior(.basedOnSize)
    }

    private var highestList: CGFloat {
        // The foot and the arrow take 50 of it.
        highest.isFinite ? min(460, max(120, highest - headHeight - 50)) : .infinity
    }

    private var empty: some View {
        Text(texts(.emptyText))
            .font(.system(size: 12))
            .foregroundStyle(Palette.faint)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.buttonEdge, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])) }
    }

    private var sections: [ListSection] {
        [
            ListSection(id: .sectionAttention, rows: content.attention), ListSection(id: .sectionWaiting, rows: content.waiting),
            ListSection(id: .sectionReminders, rows: content.reminders), ListSection(id: .sectionRecent, rows: content.recent),
        ].filter { !$0.rows.isEmpty }
    }
}

private struct ListSection: Identifiable {
    var id: Texts.Key
    var rows: [PanelContent.Row]
}

private struct SectionView: View {
    let section: ListSection
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: section.id == .sectionRecent ? 5 : 8) {
            Text(texts(section.id))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.faint)
                .accessibilityAddTraits(.isHeader)
            ForEach(section.rows) { row in
                if section.id == .sectionRecent {
                    RecentRow(row: row, texts: texts, act: act)
                } else {
                    SlipView(row: row, texts: texts, act: act)
                }
            }
        }
    }
}

/// The wooden sign over the list. Says how things are, and what the hostess thinks of that.
private struct SignView: View {
    let content: PanelContent
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(content.headline).font(.system(size: 14, weight: .bold)).accessibilityAddTraits(.isHeader)
                if let line = content.teaHouse?.line {
                    Text(line)
                        .font(.system(size: 11.5))
                        // The left half of this one is empty.
                        .padding(.leading, line.hasPrefix("「") ? -5.5 : 0)
                        .accessibilityHidden(true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(texts(content.isPaused ? .resume : .pauseAll)) { act(.setPaused(!content.isPaused)) }
                .buttonStyle(PanelButton(.onWood))
                .fixedSize()
        }
        .foregroundStyle(Palette.cream)
        .padding(EdgeInsets(top: 8, leading: 13, bottom: 11, trailing: 13))
        .background(alignment: .bottom) { Palette.plankEdge.frame(height: 3) }
        .background(Palette.plank)
    }
}

/// Why nothing is sent.
private struct BannerView: View {
    let banner: PanelContent.Banner
    let act: (PanelBody.Action) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Palette.time)
            Text(banner.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button = banner.button { Button(button) { act(.settings) }.buttonStyle(PanelButton(.main)).fixedSize() }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(Palette.notice)
    }

    private var symbol: String {
        switch banner.kind {
        case .notSaved: "externaldrive.badge.exclamationmark"
        case .notSetUp: "hand.wave"
        case .paused: "pause.circle"
        case .blocked: "exclamationmark.triangle"
        case .offline: "wifi.slash"
        case .lid: "laptopcomputer.slash"
        }
    }
}

private struct FootView: View {
    let agents: [AgentContent]
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        HStack(spacing: 11) {
            ViewThatFits(in: .horizontal) {
                lights { "\($0.name) \($0.status)" }
                lights(\.name)
            }
            Spacer(minLength: 0)
            Button(texts(.settings)) { act(.settings) }
            Button(texts(.quit)) { act(.quit) }
        }
        .buttonStyle(PanelButton(.onPanel))
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.faint)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }

    private func lights(_ label: @escaping (AgentContent) -> String) -> some View {
        HStack(spacing: 11) {
            ForEach(agents) { agent in
                HStack(spacing: 5) {
                    StatusLight(light: agent.light)
                    Text(verbatim: label(agent)).lineLimit(1)
                }
                .help(agent.detail ?? agent.status)
            }
        }
    }
}
