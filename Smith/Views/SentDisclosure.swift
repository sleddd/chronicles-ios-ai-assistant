import SwiftUI
import SmithCore

/// Under each of Smith's replies: what was sent to the AI to write it. Collapsed;
/// each part opens on its own.
struct SentDisclosure<Leading: View>: View {
    let info: SentInfo
    /// What sits to the left of the "What was sent" switch, on the same row.
    @ViewBuilder var leading: Leading
    @State private var open = false
    @State private var openParts: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) {
                leading
                // The controls stay on the left; "Sent to …" sits at the far right of the row
                Spacer(minLength: 12)
                Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                        Text("Sent to \(info.to)").font(Theme.rounded(11, .medium))
                    }
                    .foregroundStyle(Theme.dim)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("See exactly what went to \(info.to) for this reply")
                .accessibilityValue(open ? "Open" : "Closed")
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(info.parts) { part in
                        let partOpen = openParts.contains(part.id)
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                if partOpen { openParts.remove(part.id) } else { openParts.insert(part.id) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: partOpen ? "minus" : "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.teal)
                                    Text(part.title).font(Theme.rounded(12, .medium)).foregroundStyle(Theme.dim)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if partOpen {
                                Text(part.text)
                                    .font(Theme.mono(11)).foregroundStyle(Theme.dim).lineSpacing(3)
                                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: 640, alignment: .leading)
                .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.07)))
            }
        }
    }
}
