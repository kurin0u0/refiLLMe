import RefillCore
import RefillPanel
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    private var texts: Texts { model.texts }

    var body: some View {
        Form {
            AgentsSection(model: model, offersTest: true)
            FullAccessSection(model: model)
            Section(texts(.whenToContinue)) {
                Toggle(isOn: setting(\.continuesAfterWeekly)) {
                    Text(texts(.weeklyToo))
                    Text(texts(.weeklyTooDetail))
                }
                Picker(selection: setting(\.maxInARow)) {
                    ForEach(choices([3, 5, 10, 20, 50], and: model.settings.maxInARow), id: \.self) { count in
                        Text(texts(.timesInARow, ["count": String(count)])).tag(count)
                    }
                } label: {
                    Text(texts(.maxInARow))
                    Text(texts(.maxInARowDetail))
                }
                Picker(selection: setting(\.maxHoursLate)) {
                    ForEach(choices([3, 6, 12, 24, 48], and: model.settings.maxHoursLate), id: \.self) { hours in
                        Text(texts(.hoursLate, ["count": String(hours)])).tag(hours)
                    }
                } label: {
                    Text(texts(.maxHoursLate))
                    Text(texts(.maxHoursLateDetail))
                }
            }
            Section {
                NotificationPermissionRow(model: model)
                Toggle(texts(.notifyWaiting), isOn: setting(\.notifiesWaiting))
                Toggle(texts(.notifyContinued), isOn: setting(\.notifiesContinued))
                Toggle(texts(.notifyAttention), isOn: setting(\.notifiesAttention))
            }
            Section(texts(.general)) {
                Toggle(isOn: setting(\.showsCharacters)) {
                    Text(texts(.showsCharacters))
                    Text(credit)
                }
                LoginItemRow(texts: texts, status: model.loginItem, isOn: Binding {
                    model.loginItem == .on || model.loginItem == .needsApproval
                } set: { model.setLoginItem($0) })
                LogRow(model: model)
            }
        }
        .formStyle(.grouped)
        .scrollsIfNeeded()
        .frame(width: 500)
        .frame(maxHeight: AppWindow.highestContent)
    }

    /// With a link to the artist, which is written in Markdown.
    private var credit: AttributedString {
        let text = texts(.charactersCredit)
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    private func setting<Value: Sendable>(_ path: WritableKeyPath<RefillCore.Settings, Value> & Sendable) -> Binding<Value> {
        Binding { model.settings[keyPath: path] } set: { value in model.change { $0[keyPath: path] = value } }
    }

    /// The file may hold a number that is not among the usual ones.
    private func choices(_ usual: [Int], and current: Int) -> [Int] { Set(usual + [current]).sorted() }
}
