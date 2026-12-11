import SwiftUI

/// Settings → Home widgets: which widgets Home shows.
struct HomeWidgetsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScreenTemplate(title: "Home widgets", showsBack: true) {
            SmithText("Choose what Home shows. Today’s Plan stays at the top; the rest follow in this order.", .detail)
                .fixedSize(horizontal: false, vertical: true)
            RowGroup {
                ForEach(HomeWidget.allCases) { widget in
                    Toggle(isOn: binding(widget)) {
                        HStack(spacing: Theme.Space.large) {
                            AccentIcon(systemName: widget.icon).frame(minWidth: 28)
                            SmithText(widget.title, .rowTitle)
                        }
                    }
                    .toggleStyle(.trailingSwitch)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func binding(_ widget: HomeWidget) -> Binding<Bool> {
        Binding(
            get: { !app.store.settings.hiddenHomeWidgets.contains(widget.rawValue) },
            set: { shows in
                app.store.updateLocalSettings { settings in
                    settings.hiddenHomeWidgets.removeAll { $0 == widget.rawValue }
                    if !shows { settings.hiddenHomeWidgets.append(widget.rawValue) }
                }
            })
    }
}
