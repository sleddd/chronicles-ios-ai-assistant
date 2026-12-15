import SwiftUI
import SmithCore

/// Finance, as in Chronicles: Budget (the balance and the month's bills, the budget by category,
/// spending, and every bill and subscription), Reports, Goals, Savings and Debts, under one title
/// on their wallpaper. Read from Chronicles when it opens, and changed here as there.
struct FinanceScreen: View {
    enum Tab: String, CaseIterable, Hashable {
        case budget, reports, goals, savings, debts
        var title: String { rawValue.capitalized }
    }

    @Environment(AppModel.self) private var app
    @State private var tab = Tab.budget
    @State private var model: FinanceModel?
    @State private var editor: FinanceEditorItem?
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        ScreenTemplate(title: "Finance", showsBack: true, showsWallpaper: true) {
            UnderlineTabBar(tabs: Tab.allCases, selection: $tab) { $0.title }.padding(.top, Theme.Space.small)
        } content: {
            Group {
                if let model { page(model) } else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                if abs(newWidth - contentWidth) >= 1 { contentWidth = newWidth }
            }
        }
        .task {
            if model == nil { model = FinanceModel(chronicles: app.chronicles) }
            await model?.load()
        }
        .onChange(of: app.chronicles.isUnlocked) { Task { await model?.load() } }
        .sheet(item: $editor) { item in
            if let model { FinanceEditorSheet(item: item, model: model).smithSheet().environment(app) }
        }
    }

    @ViewBuilder private func page(_ model: FinanceModel) -> some View {
        let isWide = contentWidth >= PlanningScreen.wideFrom
        let open: (FinanceEditorItem) -> Void = { editor = $0 }
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        case .problem(let problem):
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                FinanceNote(text: words(for: problem))
                if case .other = problem { PlanPill(title: "Try again") { Task { await model.load() } } }
            }
        case .ready:
            VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
                if let problem = model.saveProblem {
                    HStack(alignment: .top) {
                        SmithText(problem, .detail, color: Theme.rose)
                        Spacer()
                        Button("Dismiss") { model.saveProblem = nil }.buttonStyle(.tap).font(Theme.openSans(13)).foregroundStyle(Theme.soft)
                    }
                }
                switch tab {
                case .budget: FinanceBudgetTab(model: model, isWide: isWide, open: open)
                case .reports: FinanceReportsTab(model: model, isWide: isWide)
                case .goals: FinanceGoalsTab(model: model, isWide: isWide, open: open)
                case .savings: FinanceSavingsTab(model: model, isWide: isWide, open: open)
                case .debts: FinanceDebtsTab(model: model, isWide: isWide, open: open)
                }
            }
        }
    }

    private func words(for problem: FinanceProblem) -> String {
        switch problem {
        case .locked: "Unlock Smith to see your finances from Chronicles."
        case .other(let reason): "Your finances couldn't be read from Chronicles. \(reason)"
        }
    }
}
