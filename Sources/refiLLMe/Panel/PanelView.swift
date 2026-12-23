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
            PanelBody(content: PanelContent(model.snapshot, health: model.health, now: context.date, texts: model.texts), texts: model.texts) { act($0) }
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
    let act: (Action) -> Void

    @SwiftUI.State private var listHeight: CGFloat = 0
    private let highestList: CGFloat = 460

    var body: some View {
        VStack(spacing: 0) {
            header
            if let banner = content.banner { BannerView(banner: banner, act: act) }
            Divider()
            if content.isEmpty { empty } else { list }
            Divider()
            footer
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 8) {
            CupLogo()
            Text(verbatim: AppInfo.name).font(.system(size: 14, weight: .semibold))
            Spacer()
            Button(texts(content.isPaused ? .resume : .pauseAll)) { act(.setPaused(!content.isPaused)) }
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Text(texts(.emptyTitle)).font(.system(size: 13, weight: .medium))
            Text(texts(.emptyText))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    if section.id != sections.first?.id { Divider() }
                    SectionView(section: section, texts: texts, act: act)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        }
        .frame(height: min(listHeight, highestList))
        .scrollBounceBehavior(.basedOnSize)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            ForEach(content.agents) { agent in
                HStack(spacing: 5) {
                    StatusLight(light: agent.light)
                    Text(verbatim: "\(agent.name) \(agent.status)")
                }
                .help(agent.detail ?? "")
            }
            Spacer(minLength: 0)
            Button(texts(.settings)) { act(.settings) }
            Button(texts(.quit)) { act(.quit) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var sections: [ListSection] {
        [
            ListSection(id: .sectionAttention, rows: content.attention), ListSection(id: .sectionWaiting, rows: content.waiting),
            ListSection(id: .sectionReminders, rows: content.reminders), ListSection(id: .sectionRecent, rows: content.recent),
        ].filter { !$0.rows.isEmpty }
    }
}

struct ListSection: Identifiable {
    var id: Texts.Key
    var rows: [PanelContent.Row]
}

private struct SectionView: View {
    let section: ListSection
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: section.id == .sectionRecent ? 6 : 12) {
            Text(texts(section.id))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(section.rows) { row in
                if section.id == .sectionRecent {
                    RecentRow(row: row, texts: texts, act: act)
                } else {
                    ConversationRow(row: row, texts: texts, act: act)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ConversationRow: View {
    let row: PanelContent.Row
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TitleButton(row: row, texts: texts, act: act).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Text(row.status)
                    .font(.system(size: 12, weight: row.isStatusProminent ? .semibold : .regular))
                    .foregroundStyle(row.isStatusProminent ? AnyShapeStyle(Color.refillText) : AnyShapeStyle(.primary))
                    .monospacedDigit()
                    .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.detail).foregroundStyle(.secondary)
                if row.isFullAccess {
                    Text(texts(.fullAccessTag))
                        .font(.system(size: 10))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.refill, lineWidth: 1))
                }
                Spacer(minLength: 4)
                if let note = row.note { Text(note).foregroundStyle(.secondary).monospacedDigit() }
            }
            .font(.system(size: 12))
            if let explanation = row.explanation {
                Text(explanation).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            if !row.buttons.isEmpty || row.canDismiss {
                HStack(spacing: 6) {
                    ForEach(row.buttons, id: \.self) { button in
                        Button(button.title(texts)) { act(.press(button, row)) }
                            .help(button.hint(texts) ?? "")
                    }
                    if row.canDismiss {
                        Button(texts(.dismiss)) { act(.dismiss(row)) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                    }
                }
                .controlSize(.small)
                .font(.system(size: 11))
                .padding(.top, 3)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct RecentRow: View {
    let row: PanelContent.Row
    let texts: Texts
    let act: (PanelBody.Action) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TitleButton(row: row, texts: texts, act: act)
            Spacer(minLength: 4)
            Text(row.status).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .font(.system(size: 12))
    }
}

/// The name of a conversation. Opens it.
private struct TitleButton: View {
    let row: PanelContent.Row
    let texts: Texts
    let act: (PanelBody.Action) -> Void
    @SwiftUI.State private var isUnderPointer = false

    var body: some View {
        Button { act(.press(.open, row)) } label: {
            Text(row.title).lineLimit(1).truncationMode(.tail).underline(isUnderPointer)
        }
        .buttonStyle(.plain)
        .onHover { isUnderPointer = $0 }
        .help("\(row.title)\n\(texts(.openHint))")
    }
}

private struct BannerView: View {
    let banner: PanelContent.Banner
    let act: (PanelBody.Action) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
            Text(banner.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button = banner.button { Button(button) { act(.settings) }.controlSize(.small) }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.refill.opacity(0.18))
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
