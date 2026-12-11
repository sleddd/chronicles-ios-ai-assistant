import SwiftUI
import SmithCore

/// The pills under an answer ("will remember", "Changed … · Undo"): faded like
/// Smith's own bubble, so they sit back while their text still reads.
enum ChatPill {
    static let fill = Color.white.opacity(0.07)
    static let edge = Color.white.opacity(0.05)
}

/// "Logged oatmeal for breakfast · Undo" — for two minutes after Smith acts in Chronicles.
struct UndoChips: View {
    @Environment(AppModel.self) private var app
    @State private var undoError: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            VStack(alignment: .leading, spacing: 10) {
                ForEach(app.chronicles.undoables.filter { $0.expires > timeline.date }) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "checkmark.circle").foregroundStyle(Theme.teal)
                        Text(item.summary).font(Theme.rounded(13, .regular)).foregroundStyle(Theme.soft)
                            .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                        Button("Undo") { Task { undoError = await app.chronicles.undo(item) } }
                            .buttonStyle(.tap).font(Theme.rounded(12, .medium)).foregroundStyle(Theme.planAccent)
                            .disabled(app.chronicles.undoing.contains(item.id))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(ChatPill.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(ChatPill.edge))
                }
            }
            .onChange(of: timeline.date) { _, now in app.chronicles.dropExpiredUndos(now: now) }
            .alert("Undo failed", isPresented: Binding(get: { undoError != nil }, set: { if !$0 { undoError = nil } })) {
                Button("OK") { undoError = nil }
            } message: {
                Text(undoError ?? "")
            }
        }
    }
}
