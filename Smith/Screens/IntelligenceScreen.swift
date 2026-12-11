import SwiftUI
import SmithCore

/// Intelligence: kinds of help to start a conversation with.
struct IntelligenceScreen: View {
    @Environment(AppModel.self) private var app
    enum Tab: String, CaseIterable { case assist, research, create, analyze
        var title: String { rawValue.capitalized }
    }
    @State private var tab = Tab.assist

    var body: some View {
        let companion = CompanionName.resolved(app.store.settings.name)
        ScreenTemplate(title: "Intelligence", showsBack: true) {
            TabStrip(tabs: Tab.allCases, selection: $tab) { $0.title }
        } content: {
            VStack(spacing: Theme.Space.medium) {
                Image(systemName: "square.3.stack.3d.top.filled").font(.system(size: 64, weight: .ultraLight))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, Theme.Space.large)
                SmithText("Coordinate Intelligence", .heroTitle)
                SmithText("Bring together different kinds of intelligence for deeper work.", .detail, color: Theme.soft).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, Theme.Space.large)
            .surface()
            if !app.hasAI {
                LinkRow(.aiServices, icon: "sparkles", title: "Set up an AI first", detail: "These start a conversation with \(companion)").surface()
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.medium), GridItem(.flexible())], spacing: Theme.Space.medium) {
                ForEach(starters, id: \.title) { starter in
                    ActionTile(icon: starter.icon, title: starter.title) { begin(with: starter.opening) }
                        .disabled(!app.hasAI).opacity(app.hasAI ? 1 : 0.5)
                }
            }
        }
    }

    private struct Starter { let icon: String; let title: String; let opening: String }

    private var starters: [Starter] {
        switch tab {
        case .assist: [Starter(icon: "magnifyingglass", title: "Research a Topic", opening: "I'd like to research "),
                       Starter(icon: "chart.bar.doc.horizontal", title: "Analyze Information", opening: "Help me analyze "),
                       Starter(icon: "calendar.badge.plus", title: "Create a Plan", opening: "Help me make a plan for "),
                       Starter(icon: "lightbulb", title: "Explore an Idea", opening: "I want to explore an idea: ")]
        case .research: [Starter(icon: "magnifyingglass", title: "Research a Topic", opening: "I'd like to research "),
                         Starter(icon: "arrow.left.arrow.right", title: "Compare Options", opening: "Help me compare "),
                         Starter(icon: "checkmark.seal", title: "Check a Claim", opening: "Can you help me check whether "),
                         Starter(icon: "books.vertical", title: "Find Sources", opening: "Help me find good sources on ")]
        case .create: [Starter(icon: "calendar.badge.plus", title: "Create a Plan", opening: "Help me make a plan for "),
                       Starter(icon: "square.and.pencil", title: "Write Something", opening: "Help me write "),
                       Starter(icon: "lightbulb", title: "Brainstorm", opening: "Let's brainstorm ideas for "),
                       Starter(icon: "list.bullet.indent", title: "Make an Outline", opening: "Help me outline ")]
        case .analyze: [Starter(icon: "chart.bar.doc.horizontal", title: "Analyze Information", opening: "Help me analyze "),
                        Starter(icon: "waveform.path.ecg", title: "Find Patterns", opening: "Help me find patterns in "),
                        Starter(icon: "scale.3d", title: "Weigh a Decision", opening: "Help me weigh a decision about "),
                        Starter(icon: "calendar", title: "Review My Week", opening: "Help me look back over my week.")]
        }
    }

    /// Opens the conversation with the start of a request in the box, ready to finish and send.
    private func begin(with opening: String) {
        app.draft = opening
        app.showChat = true
    }
}
