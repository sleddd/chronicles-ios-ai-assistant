import SwiftUI
import SmithCore

/// A slider for a saved value: it moves freely, and saves once when let go.
struct CommitSlider: View {
    let value: Double
    let commit: (Double) -> Void
    @State private var position = 0.0
    @State private var dragging = false

    var body: some View {
        Slider(value: $position) { editing in
            dragging = editing
            if !editing, position != value { commit(position) }
        }
        .onAppear { position = value }
        .onChange(of: value) { _, savedValue in if !dragging { position = savedValue } }
    }
}
