import SwiftUI

/// A quick action as a small pill with an icon: "Add task", "Journal".
struct ActionChip: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.small) {
                Image(systemName: systemImage).font(.system(size: 15, weight: .light)).foregroundStyle(Theme.accent)
                Text(verbatim: title).font(Theme.openSans(15, .regular)).foregroundStyle(Theme.text)
            }
            .padding(.horizontal, Theme.Space.large).frame(height: 44)
            .overlay(Capsule().stroke(Color.white.opacity(0.22)))
            .contentShape(Capsule())
        }
        .buttonStyle(.tap)
    }
}
