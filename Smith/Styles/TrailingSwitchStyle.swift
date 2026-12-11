import SwiftUI

/// A setting's switch at the right edge of its row, its words at the left, in the accent: as the
/// widgets set their controls at the end of a line.
struct TrailingSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 16) {
            configuration.label.frame(maxWidth: .infinity, alignment: .leading)
            SmallSwitch(isOn: configuration.$isOn)
        }
    }
}

/// The switch a size down from the system's, so it sits in proportion with a line of text.
struct SmallSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        #if os(iOS)
        Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).tint(Theme.planAccent)
            .scaleEffect(0.78).frame(width: 51 * 0.78, height: 31 * 0.78)
        #else
        Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).tint(Theme.planAccent).controlSize(.small)
        #endif
    }
}

extension ToggleStyle where Self == TrailingSwitchStyle {
    static var trailingSwitch: TrailingSwitchStyle { TrailingSwitchStyle() }
}
