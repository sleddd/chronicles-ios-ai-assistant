import SwiftUI
import SmithCore

/// The search box on the Me page and in the Letters box.
struct SearchPill: View {
    @Binding var text: String
    let prompt: String
    var radius: CGFloat = 14

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain).focusEffectDisabled()
                .accessibilityLabel(prompt)
        }
        .font(Theme.rounded(14))
        .padding(.horizontal, 16).frame(height: 40)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.09)))
    }
}
