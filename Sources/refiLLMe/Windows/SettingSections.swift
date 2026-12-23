import RefillCore
import RefillPanel
import SwiftUI

/// Codex and Antigravity: how they are doing, and who looks after them.
struct AgentsSection: View {
    let model: AppModel
    var offersTest = false

    private var texts: Texts { model.texts }
    private var agents: [AgentContent] {
        Agent.allCases.compactMap { agent in model.health[agent].map { AgentContent(agent, $0, model.settings, texts) } }
    }

    var body: some View {
        Section(texts(.onThisMac)) {
            ForEach(agents) { agent in
                LabeledContent {
                    HStack(spacing: 6) {
                        StatusLight(light: agent.light)
                        Text(agent.status)
                        if agent.isLeftToOther {
                            Button(texts(.takeOver)) { model.change { $0.unmanaged.remove(agent.id) } }
                        }
                        if offersTest, agent.canBeTested { TestButton(agent: agent.id, model: model) }
                    }
                } label: {
                    Text(verbatim: agent.name)
                    if let detail = agent.detail { Text(detail) }
                }
                ForEach(agent.rivals) { rival in RivalRow(rival: rival, agent: agent, model: model) }
                ForEach(agent.harmless, id: \.self) { tool in
                    LabeledContent(texts(.rivalHarmless, ["tool": tool])) {
                        Button(texts(.undo)) { model.change { $0.harmlessTools.remove(tool) } }
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct StatusLight: View {
    let light: AgentContent.Light

    var body: some View {
        Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(color).accessibilityHidden(true)
    }

    private var symbol: String { light == .bad ? "exclamationmark.triangle.fill" : "circle.fill" }

    private var color: Color {
        switch light {
        case .good: .green
        case .bad: .orange
        case .off: .gray
        }
    }
}

/// Another tool does the same. Says how to stop it and never does that by itself.
private struct RivalRow: View {
    let rival: AgentContent.Rival
    let agent: AgentContent
    let model: AppModel

    @SwiftUI.State private var isStillThere = false

    private var texts: Texts { model.texts }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(rival.title, systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .fontWeight(.semibold)
            Text(texts(.rivalWhy)).foregroundStyle(.secondary)
            Text(rival.wayOut)
            if let command = rival.command {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: command).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button(texts(.copy)) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                if rival.needsWord {
                    Button(texts(.rivalIsOff)) { model.change { $0.harmlessTools.insert(rival.name) } }
                }
                Button(texts(.rivalCheckAgain)) {
                    Task {
                        await model.lookAround()
                        // Otherwise this row is gone by now.
                        isStillThere = true
                    }
                }
                .disabled(model.isLookingAround)
                Button(texts(.rivalLeave, ["agent": agent.name, "tool": rival.name])) {
                    model.change { $0.unmanaged.insert(agent.id) }
                }
                if isStillThere, !model.isLookingAround { Text(texts(.rivalStillThere)).foregroundStyle(.secondary) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }
}

/// The one question that has to be asked, because the answer can do harm.
struct FullAccessSection: View {
    let model: AppModel

    private var texts: Texts { model.texts }

    var body: some View {
        Section {
            Picker(selection: Binding { model.settings.fullAccess } set: { choice in model.change { $0.fullAccess = choice } }) {
                Text(texts(.fullAccessContinue)).tag(RefillCore.Settings.FullAccessChoice.continueToo)
                Text(texts(.fullAccessRemind)).tag(RefillCore.Settings.FullAccessChoice.remindOnly)
            } label: {
                Text(texts(.fullAccessQuestion))
                Text(texts(.fullAccessWhy))
            }
            .pickerStyle(.radioGroup)
        } footer: {
            if model.settings.fullAccess == .undecided {
                Text(texts(.fullAccessUndecided)).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct LoginItemRow: View {
    let texts: Texts
    let status: LoginItem.Status
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(texts(.openAtLogin))
            if status == .impossible { Text(texts(.loginImpossible)) }
            if status == .needsApproval { Text(texts(.loginNeedsApproval)) }
        }
        .disabled(status == .impossible)
        if status == .needsApproval {
            Button(texts(.openSystemSettings)) { LoginItem.openSystemSettings() }
        }
    }
}

/// Saves the log where the user wants it.
struct LogRow: View {
    let model: AppModel

    var body: some View {
        LabeledContent {
            Button(model.texts(.exportLog), action: export)
        } label: {
            Text(model.texts(.log))
            Text(model.texts(.logDetail))
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = model.texts(.logFile) + ".txt"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try Data(model.logReport.utf8).write(to: file)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

/// Whether macOS lets notifications through.
struct NotificationPermissionRow: View {
    let model: AppModel

    private var texts: Texts { model.texts }

    var body: some View {
        LabeledContent {
            switch model.notifications {
            case .notAsked: Button(texts(.notificationsAllow)) { Task { await model.askForNotifications() } }
            case .allowed: Text(texts(.notificationsAllowed))
            case .refused: Button(texts(.openSystemSettings)) { Notifier.openSystemSettings() }
            case .borrowed: EmptyView()
            }
        } label: {
            Text(texts(.notifications))
            switch model.notifications {
            case .notAsked: Text(texts(.notificationsNotAsked))
            case .allowed: EmptyView()
            case .refused: Text(texts(.notificationsRefused))
            case .borrowed: Text(texts(.notificationsBorrowed))
            }
        }
    }
}
