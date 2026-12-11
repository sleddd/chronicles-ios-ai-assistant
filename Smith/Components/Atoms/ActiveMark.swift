import SwiftUI

extension View {
    /// The chosen item in a list: a thin accent bar down its left edge, nothing around or behind it.
    func activeMark(_ isActive: Bool) -> some View {
        overlay(alignment: .leading) {
            if isActive {
                Capsule().fill(Theme.planAccent).frame(width: 3).padding(.vertical, 6)
                    .transition(.opacity)
            }
        }
    }
}
