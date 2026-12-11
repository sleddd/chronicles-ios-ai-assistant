import SwiftUI

/// One linguistic voice to choose: a ring that fills when it's the chosen one, its title, an
/// optional line on what it does with language, and how it puts things in the situations shown.
/// Used in Settings (by name) and in the first-run voice choice (as "Voice A", "Voice B"…).
struct VoiceStyleOption: View {
    let title: String
    var detail: String?
    let samples: [String]
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(isSelected ? Theme.teal : Theme.faint)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title).font(Theme.rounded(16, .medium)).foregroundStyle(Theme.text)
                    if let detail { Caption(detail, size: 12, color: Theme.dim) }
                    ForEach(samples, id: \.self) { sample in
                        Text(verbatim: "“\(sample)”")
                            .font(Theme.rounded(14)).italic().foregroundStyle(Theme.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
