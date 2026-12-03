import SwiftUI
import SmithCore

/// The two small editors opened from the Me page (and from a "will remember" pill in the chat).
struct FactEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let fact: Fact?
    @State private var text = ""
    @State private var category: Fact.Category = .aboutYou

    var body: some View {
        GlassSheet(title: fact == nil ? "Add something about me" : "Edit") {
            TextField("", text: $text, prompt: Text("e.g. Likes short hikes on Sunday mornings").foregroundStyle(Theme.faint), axis: .vertical)
                .textFieldStyle(.plain).font(Theme.rounded(17)).padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("About me")
            Picker("Category", selection: $category) { ForEach(Fact.Category.allCases, id: \.self) { Text($0.label).tag($0) } }
                .padding(.top, 10)
            Button("Save") {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                if let fact { app.store.aboutYou.edit(fact.id, text: t, category: category) }
                else { app.store.aboutYou.add(t, category: category) }
                dismiss()
            }
            .buttonStyle(.borderedProminent).tint(Theme.violet).padding(.top, 16)
        }
        .onAppear { text = fact?.text ?? ""; category = fact?.category ?? .aboutYou }
    }
}

struct SummaryEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let summary: ConversationSummary
    @State private var text = ""
    var body: some View {
        GlassSheet(title: "Edit summary") {
            TextField("", text: $text, axis: .vertical).textFieldStyle(.plain).font(Theme.rounded(16))
                .accessibilityLabel("Summary")
                .padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            Button("Save") {
                // An emptied summary isn't saved: deleting one is done from the list
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                app.store.editConversation(summary.id, text: t)
                dismiss()
            }
            .buttonStyle(.borderedProminent).tint(Theme.violet).padding(.top, 16)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear { text = summary.text }
    }
}
