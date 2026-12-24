import RefillCore
import RefillPanel
import RefillRuntime
import SwiftUI

/// Opens the sheet.
struct TestButton: View {
    let agent: Agent
    let model: AppModel
    @SwiftUI.State private var isOpen = false

    var body: some View {
        Button(model.texts(.testOpen)) {
            Task {
                await model.prepareTest(of: agent)
                isOpen = true
            }
        }
        .sheet(isPresented: $isOpen) {
            if let test = model.test { TestView(run: test, texts: model.texts) { isOpen = false } }
        }
    }
}

/// Sends one harmless message to a conversation the user picks, and shows how far it gets.
struct TestView: View {
    let run: TestRun
    let texts: Texts
    let close: () -> Void
    @SwiftUI.State private var choice: Conversation?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(texts(.testTitle, ["agent": texts.name(run.agent)])).font(.headline)
                Text(texts(.testText)).foregroundStyle(.secondary)
            }
            if run.conversations.isEmpty {
                Label(texts(.testNoConversation), systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            } else {
                Picker(texts(.testConversation), selection: $choice) {
                    Text(texts(.testChoose)).tag(Conversation?.none)
                    Divider()
                    ForEach(run.conversations) { conversation in
                        Text(verbatim: "\(conversation.title)  \(texts.time(conversation.lastUsed, now: Date()))").tag(Conversation?.some(conversation))
                    }
                }
                .disabled(run.isRunning)
            }
            if let progress = run.progress { Steps(content: TestContent(progress, now: Date(), texts: texts)) }
            HStack {
                Spacer()
                buttons
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 440)
        // Otherwise nobody would hear whether the message could be taken back.
        .interactiveDismissDisabled(run.isRunning)
    }

    @ViewBuilder
    private var buttons: some View {
        if run.isRunning {
            Button(texts(.cancel), role: .cancel) { run.cancel() }.keyboardShortcut(.cancelAction)
        } else {
            Button(texts(run.progress == nil ? .cancel : .done), role: .cancel, action: close).keyboardShortcut(.cancelAction)
            if !run.conversations.isEmpty {
                Button(texts(run.progress == nil ? .testSend : .testAgain)) {
                    if let choice { run.start(in: choice) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(choice == nil)
            }
        }
    }
}

private struct Steps: View {
    let content: TestContent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(content.rows) { row in
                HStack(spacing: 8) {
                    sign(row.mark).frame(width: 16, height: 16)
                    Text(row.text).foregroundStyle(row.mark == .ahead ? .secondary : .primary)
                }
                .accessibilityElement(children: .combine)
            }
            if let result = content.result { Text(result).fontWeight(.medium).padding(.top, 4) }
        }
    }

    @ViewBuilder
    private func sign(_ mark: TestContent.Mark) -> some View {
        switch mark {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .current: ProgressView().controlSize(.small)
        case .ahead: Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }
}
