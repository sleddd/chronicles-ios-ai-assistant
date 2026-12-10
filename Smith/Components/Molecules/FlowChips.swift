import SwiftUI

/// Phrases as removable chips that wrap onto new lines.
struct FlowChips: View {
    let items: [String]
    let remove: (String) -> Void
    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                HStack(spacing: 6) {
                    Text(item).font(Theme.rounded(13)).foregroundStyle(Theme.text)
                    Button { remove(item) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.tap).foregroundStyle(Theme.dim).help("Remove").accessibilityLabel("Remove \(item)")
                }
                .padding(.horizontal, 12).frame(height: 30)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.1)))
            }
        }
    }
}
