import SwiftUI

/// A field in a dark pill with a thin slate-blue outline, as on the unlock screen. A touch
/// anywhere on the pill starts typing in it.
struct OutlineField<Field: View>: View {
    var onTap: () -> Void = {}
    @ViewBuilder var field: Field

    var body: some View {
        field
            .textFieldStyle(.plain).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
            .padding(.horizontal, 22).frame(height: 52)
            .background(Theme.fieldNight, in: Capsule())
            .overlay(Capsule().stroke(Theme.fieldNightEdge, lineWidth: 1))
            .contentShape(Capsule())
            .onTapGesture(perform: onTap)
    }
}
