import SwiftUI

/// A setting on one line: what it is at the left, its control (a menu, a button) at the right.
struct SettingRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title; self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Text(verbatim: title).frame(maxWidth: .infinity, alignment: .leading)
            control.fixedSize()
        }
    }
}

extension ContainerValues {
    /// Set on the explaining words under a setting (Caption): a settings card keeps them with
    /// the setting above them, rather than setting them apart with a line.
    @Entry var isSettingNote = false
}
