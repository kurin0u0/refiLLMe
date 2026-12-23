import RefillCore
import RefillPanel
import SwiftUI

/// The first thing people see. One page, and nothing is sent before `Start`.
struct SetupView: View {
    let model: AppModel
    var highest: CGFloat?
    let finished: () -> Void
    @SwiftUI.State private var opensAtLogin = true

    private var texts: Texts { model.texts }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                CupLogo(size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(texts(.setupTitle)).font(.system(size: 20, weight: .semibold))
                    Text(texts(.setupText)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 4)
            Form {
                AgentsSection(model: model)
                FullAccessSection(model: model)
                Section {
                    NotificationPermissionRow(model: model)
                    LoginItemRow(texts: texts, status: model.loginItem, isOn: $opensAtLogin)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollsIfNeeded()
            HStack {
                Spacer()
                Button(texts(.setupStart)) {
                    model.finishSetup(opensAtLogin: opensAtLogin)
                    finished()
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .frame(width: 500)
        .frame(maxHeight: highest ?? AppWindow.highestContent)
    }
}
