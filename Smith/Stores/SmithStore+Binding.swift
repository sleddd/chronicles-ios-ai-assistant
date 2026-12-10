import SwiftUI
import SmithCore

extension SmithStore {
    /// A switch or picker bound straight to one setting (saved as it changes).
    func setting<T>(_ path: WritableKeyPath<SmithSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { newValue in self.updateSettings { settings in settings[keyPath: path] = newValue } })
    }
}
