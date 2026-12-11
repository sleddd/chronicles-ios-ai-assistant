import SwiftUI
import SmithCore

/// Notifications: when Smith nudges you to export, sync or reinstall.
struct NotificationsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        ScreenTemplate(title: "Notifications", showsBack: true) {
            RowGroup(title: "Tell me when data is behind", icon: "bell") {
                SettingRow("After") {
                    Picker("After", selection: store.setting(\.freshness.threshold)) {
                        ForEach(Freshness.Threshold.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
                .font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                .padding(.vertical, 12)
                ToggleRow(title: "Export reminders", isOn: store.setting(\.freshness.exportReminders))
                ToggleRow(title: "Sync reminders", isOn: store.setting(\.freshness.syncReminders))
                #if os(iOS)
                ToggleRow(title: "Install reminders", detail: "A nudge before this install expires", isOn: store.setting(\.freshness.installReminders))
                #endif
            }
            LinkRow(.reminders, icon: "alarm", title: "Reminders", detail: "The ones you set with Smith").surface()
        }
    }
}
