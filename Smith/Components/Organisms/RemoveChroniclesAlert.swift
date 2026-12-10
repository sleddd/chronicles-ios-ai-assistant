import SwiftUI
import SmithCore

private struct RemoveChroniclesAlert: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert("Remove Chronicles data?", isPresented: $isPresented) {
            Button("Remove", role: .destructive) { app.chronicles.removeChroniclesData(); app.brain.refreshHeadline() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(app.store.settings.name) signs out of Chronicles and deletes your tasks, events, goals, habits, bill dates and journal summaries from this device. What \(app.store.settings.name) knows about you, conversation summaries, letters and settings stay. Connect or import again to bring Chronicles back.")
        }
    }
}

extension View {
    /// "Remove Chronicles data?", asked from the settings wheel and from Settings.
    func removeChroniclesAlert(isPresented: Binding<Bool>) -> some View {
        modifier(RemoveChroniclesAlert(isPresented: isPresented))
    }
}
