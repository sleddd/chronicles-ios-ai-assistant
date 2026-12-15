import SwiftUI
import SmithCore

// Finance's forms, each in a sheet with Cancel, its title and Save (and Delete once it exists):
// the balance and income, a bill, part of a bill paid, a spending line, the categories, a
// category's budget, a finance goal, a savings fund and a debt. The same fields and checks as
// Chronicles' own forms.

/// What Finance opens to change.
enum FinanceEditorItem: Identifiable, Equatable {
    case balance, income, categories
    case categoryBudget(String)
    case bill(String?)
    case payPart(billID: String, due: String)
    case expense(String)
    case goal(String?)
    case fund(String?)
    case debt(String?)

    var id: String {
        switch self {
        case .balance: "balance"; case .income: "income"; case .categories: "categories"
        case .categoryBudget(let id): "categoryBudget:\(id)"
        case .bill(let id): "bill:\(id ?? "new")"
        case .payPart(let billID, let due): "payPart:\(billID):\(due)"
        case .expense(let id): "expense:\(id)"
        case .goal(let id): "goal:\(id ?? "new")"
        case .fund(let id): "fund:\(id ?? "new")"
        case .debt(let id): "debt:\(id ?? "new")"
        }
    }
}

struct FinanceEditorSheet: View {
    let item: FinanceEditorItem
    let model: FinanceModel

    var body: some View {
        switch item {
        case .balance: BalanceEditor(model: model)
        case .income: IncomeEditor(model: model)
        case .categories: CategoriesEditor(model: model)
        case .categoryBudget(let id): CategoryBudgetEditor(model: model, categoryID: id)
        case .bill(let id): BillEditor(model: model, billID: id)
        case .payPart(let billID, let due): PayPartEditor(model: model, billID: billID, due: due)
        case .expense(let id): ExpenseEditor(model: model, expenseID: id)
        case .goal(let id): FinanceGoalEditor(model: model, goalID: id)
        case .fund(let id): FundEditor(model: model, potID: id)
        case .debt(let id): DebtEditor(model: model, potID: id)
        }
    }
}

/// Why a finance form can't save, when it can't.
@MainActor private func lockedNote(_ model: FinanceModel) -> String? {
    model.canChange ? nil : "Unlock Smith to change your finances."
}

// MARK: the balance and income

private struct BalanceEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    @State private var amount = ""

    var body: some View {
        let cents = Finance.parseMoney(amount)
        PlanSheet(title: "Current balance", canSave: model.canChange && cents != nil, isSaving: false, note: lockedNote(model),
                  onSave: { if let cents { Task { await model.setBalance(cents: cents) }; dismiss() } }) {
            FinanceNote(text: "What you have to spend right now, across all your accounts. Enter it once and it keeps itself current. Bills you mark paid and spending you log come off it, and you can update it whenever you check your accounts.")
            MoneyField(label: "Current balance", text: $amount)
        }
        .onAppear {
            if let snapshot = model.book.balance { amount = Finance.moneyField(Finance.balanceNow(snapshot, model.book).cents) }
        }
    }
}

private struct IncomeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    @State private var amount = ""

    var body: some View {
        let cents = Finance.parseMoney(amount)
        PlanSheet(title: "Income a month", canSave: model.canChange && (cents ?? -1) >= 0, isSaving: false, note: lockedNote(model),
                  onSave: { if let cents, cents >= 0 { Task { await model.setIncome(cents: cents) }; dismiss() } }) {
            FinanceNote(text: "What you expect to come in each month. The budget weighs what you've budgeted against it.")
            MoneyField(label: "Income a month", text: $amount)
        }
        .onAppear { amount = Finance.moneyField(model.book.incomeCents) }
    }
}

private struct CategoryBudgetEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let categoryID: String
    @State private var amount = ""

    var body: some View {
        let category = model.book.categories.first { $0.id == categoryID }
        let cents = Finance.parseMoney(amount.isEmpty ? "0" : amount)
        PlanSheet(title: category?.name ?? "Category", canSave: model.canChange && (cents ?? -1) >= 0 && category != nil, isSaving: false,
                  note: lockedNote(model), onSave: {
            if let cents, cents >= 0 { Task { await model.updateCategory(categoryID) { $0.monthlyPlannedCents = cents } }; dismiss() }
        }) {
            LabeledField(label: "Budgeted a month") { MoneyField(label: "Budgeted a month", text: $amount) }
        }
        .onAppear { amount = Finance.moneyField(category?.monthlyPlannedCents) }
    }
}

// MARK: bills

struct BillEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let billID: String?

    @State private var name = ""
    @State private var kind = FinanceBill.Kind.bill
    @State private var amount = ""
    @State private var frequency = BillSchedule.Frequency.monthly
    @State private var dueDate = Date()
    @State private var categoryID = ""
    @State private var newCategory: String?
    @State private var autopay = false
    @State private var status = FinanceBill.Status.active
    @State private var notes = ""
    @State private var problem: String?
    @State private var filled = false

    private var bill: FinanceBill? { billID.flatMap { id in model.book.bills.first { $0.id == id } } }
    private static let newCategoryChoice = "__new__"

    var body: some View {
        PlanSheet(title: billID == nil ? "New bill" : "Edit bill", saveLabel: billID == nil ? "Add bill" : "Save bill", canSave: model.canChange,
                  isSaving: false, note: lockedNote(model), problem: problem,
                  deleteLabel: billID == nil ? nil : "Delete bill", onDelete: delete, onSave: save) {
            FinanceTextField(label: "Name", text: $name, prompt: "Rent, Netflix, phone…")
            LabeledField(label: "Type") {
                SegmentedChoice(choices: FinanceBill.Kind.allCases, selection: $kind) { $0 == .bill ? "Bill" : "Subscription" }
            }
            LabeledField(label: "Amount") { MoneyField(label: "Amount", text: $amount) }
            PlanChoiceField(label: "How often", choices: Finance.frequencies, selection: $frequency) { Finance.frequencyLabel($0) }
            LabeledField(label: frequency == .once || billID != nil ? "Due date" : "Next due") {
                VStack(alignment: .leading, spacing: 6) {
                    DatePicker("Due date", selection: $dueDate, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                    SmithText(Finance.repeatNote(frequency, dueDate: PlanDates.day(dueDate)), .detail)
                }
            }
            categoryField
            Toggle(isOn: $autopay) {
                VStack(alignment: .leading, spacing: 2) {
                    SmithText("Autopay", .body)
                    SmithText("Your bank pays it on the due date. Mark it paid when it goes through.", .detail)
                }
            }
            .toggleStyle(.trailingSwitch)
            LabeledField(label: "Status") {
                SegmentedChoice(choices: FinanceBill.Status.allCases, selection: $status) { $0.rawValue.capitalized }
            }
            LabeledField(label: "Notes") {
                TextField("Notes", text: $notes, prompt: Text("Last 4 of the account, how to cancel…").foregroundStyle(Theme.dim), axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled().fieldSurface()
            }
            if let draft = draftBill { SmithText(Finance.summaryLine(draft, today: Day.key()), .detail) }
        }
        .onAppear(perform: fill)
    }

    @ViewBuilder private var categoryField: some View {
        if let typing = newCategory {
            LabeledField(label: "Category") {
                HStack {
                    FinanceTextField(label: "New category name", text: Binding(get: { typing }, set: { newCategory = $0 }), prompt: "New category name")
                    Button("Cancel") { newCategory = nil }.buttonStyle(.tap).foregroundStyle(Theme.soft)
                }
            }
        } else {
            let categories = model.book.sortedCategories.filter { !$0.archived || $0.id == categoryID }
            PlanChoiceField(label: "Category", choices: [""] + categories.map(\.id) + [Self.newCategoryChoice],
                            selection: Binding(get: { categoryID }, set: { chosen in
                                if chosen == Self.newCategoryChoice { newCategory = "" } else { categoryID = chosen }
                            })) { id in
                id.isEmpty ? "No category" : id == Self.newCategoryChoice ? "+ New category…" : model.book.categoryName(id) ?? "A category no longer there"
            }
        }
    }

    /// The form as a bill (nil while the amount isn't money).
    private var draftBill: FinanceBill? {
        guard let cents = Finance.parseMoney(amount), cents >= 0 else { return nil }
        var draft = bill ?? FinanceBill(name: "", amountCents: 0, dueDate: "")
        draft.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.kind = kind; draft.amountCents = cents; draft.frequency = frequency; draft.dueDate = PlanDates.day(dueDate)
        draft.categoryID = categoryID.isEmpty ? nil : categoryID
        draft.autopay = autopay; draft.status = status
        draft.cancelledOn = status == .cancelled ? (bill?.cancelledOn ?? Day.key()) : nil
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        return draft
    }

    private func fill() {
        guard !filled else { return }
        filled = true
        guard let bill else { return }
        name = bill.name; kind = bill.kind; amount = Finance.moneyField(bill.amountCents); frequency = bill.frequency
        dueDate = PlanDates.date(bill.dueDate) ?? Date(); categoryID = bill.categoryID ?? ""; autopay = bill.autopay
        status = bill.status; notes = bill.notes ?? ""
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { problem = "Give the bill a name."; return }
        guard var draft = draftBill else { problem = "Enter an amount like 15.99."; return }
        Task {
            // A new category typed in: made first, then the bill filed under it
            if let typed = newCategory?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
                if let existing = model.book.categories.first(where: { $0.name.lowercased() == typed.lowercased() }) {
                    draft.categoryID = existing.id
                } else {
                    let category = BudgetCategory(name: String(typed.prefix(60)), order: model.nextCategoryOrder)
                    await model.addCategory(category)
                    draft.categoryID = category.id
                }
            }
            if let billID {
                let edited = draft
                await model.updateBill(billID) { stored in
                    // What the form shows goes over the bill as it is now: its payments stay as they are
                    stored.name = edited.name; stored.kind = edited.kind; stored.amountCents = edited.amountCents
                    stored.frequency = edited.frequency; stored.dueDate = edited.dueDate; stored.categoryID = edited.categoryID
                    stored.autopay = edited.autopay; stored.status = edited.status; stored.cancelledOn = edited.cancelledOn
                    stored.notes = edited.notes
                }
            } else {
                await model.addBill(draft)
            }
        }
        dismiss()
    }

    private func delete() {
        guard let billID else { return }
        Task { await model.deleteBill(billID) }
        dismiss()
    }
}

private struct PayPartEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let billID: String
    let due: String
    @State private var amount = ""

    var body: some View {
        let bill = model.book.bills.first { $0.id == billID }
        let cents = Finance.parseMoney(amount)
        PlanSheet(title: "Pay part", saveLabel: "Pay", canSave: model.canChange && (cents ?? 0) > 0 && bill != nil, isSaving: false,
                  note: lockedNote(model), onSave: {
            guard let cents, cents > 0 else { return }
            let (dueDay, today, paymentID, paidAt) = (due, Day.key(), UUID().uuidString.lowercased(), BalanceSnapshot.now())
            Task { await model.updateBill(billID) { $0 = Finance.payPart($0, forDue: dueDay, amountCents: cents, today: today, id: paymentID, paidAt: paidAt) } }
            dismiss()
        }) {
            if let bill {
                FinanceNote(text: "Part of the \(Finance.shortDay(due, today: Day.key())) \(bill.name) bill · \(Finance.money(Finance.leftToPay(bill, due))) left")
            }
            MoneyField(label: "Amount paid", text: $amount)
        }
    }
}

// MARK: spending

/// The spending form's fields, for a new line and for one being changed.
struct SpendingFields: View {
    let model: FinanceModel
    @Binding var what: String
    @Binding var amount: String
    @Binding var date: Date
    @Binding var categoryID: String

    var body: some View {
        FinanceTextField(label: "What", text: $what, prompt: "Groceries, gas, takeout…")
        MoneyField(label: "Amount", text: $amount)
        HStack {
            DatePicker("Date", selection: $date, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
            Spacer()
            let categories = model.book.sortedCategories.filter { !$0.archived || $0.id == categoryID }
            Picker("Category", selection: $categoryID) {
                Text("No category").tag("")
                ForEach(categories) { category in Text(category.name).tag(category.id) }
            }
            .labelsHidden().tint(Theme.planAccent).fixedSize()
        }
    }
}

private struct ExpenseEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let expenseID: String
    @State private var what = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var categoryID = ""
    @State private var filled = false

    var body: some View {
        let cents = Finance.parseMoney(amount)
        let valid = !what.trimmingCharacters(in: .whitespaces).isEmpty && (cents ?? 0) > 0
        PlanSheet(title: "Spending", canSave: model.canChange && valid, isSaving: false, note: lockedNote(model),
                  deleteLabel: "Remove", onDelete: {
            Task { await model.deleteExpense(expenseID) }; dismiss()
        }, onSave: {
            guard let cents else { return }
            let (words, day, category) = (what.trimmingCharacters(in: .whitespacesAndNewlines), PlanDates.day(date), categoryID.isEmpty ? nil : categoryID)
            Task { await model.updateExpense(expenseID) { $0.description = words; $0.amountCents = cents; $0.date = day; $0.categoryID = category } }
            dismiss()
        }) {
            SpendingFields(model: model, what: $what, amount: $amount, date: $date, categoryID: $categoryID)
        }
        .onAppear {
            guard !filled, let expense = model.book.expenses.first(where: { $0.id == expenseID }) else { return }
            filled = true
            what = expense.description; amount = Finance.moneyField(expense.amountCents)
            date = PlanDates.date(expense.date) ?? Date(); categoryID = expense.categoryID ?? ""
        }
    }
}

// MARK: categories

private struct CategoriesEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    @State private var newName = ""
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var deleting: BudgetCategory?

    var body: some View {
        let categories = model.book.sortedCategories
        PlanSheet(title: "Categories", saveLabel: "Done", canSave: true, isSaving: false, note: lockedNote(model), onSave: { dismiss() }) {
            VStack(spacing: 0) {
                ForEach(Array(categories.enumerated()), id: \.element.id) { place, category in
                    row(category, place: place, count: categories.count)
                }
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.planAccent)
                    TextField("Add a category", text: $newName, prompt: Text("Add a category, like pets, kids, gifts").foregroundStyle(Theme.dim))
                        .textFieldStyle(.plain).font(Theme.openSans(15)).focusEffectDisabled().onSubmit(add)
                    if !newName.trimmingCharacters(in: .whitespaces).isEmpty { FinanceRowButton(title: "Add", action: add) }
                }
                .padding(.vertical, 12)
            }
            .disabled(!model.canChange)
            FinanceNote(text: "Archive keeps a category's history but hides it from new bills and spending; deleting leaves its lines uncategorized.")
            if categories.isEmpty {
                FinanceRowButton(title: "Add starter categories") { Task { await model.addStarterCategories() } }
            }
        }
        .confirmationDialog("Delete \(deleting?.name ?? "this category")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { Task { await model.deleteCategory(deleting.id) } }; deleting = nil }
        } message: { Text("Its bills and spending stay, uncategorized. Chronicles keeps a copy you can put back.") }
    }

    private func row(_ category: BudgetCategory, place: Int, count: Int) -> some View {
        HStack(spacing: 6) {
            VStack(spacing: 0) {
                arrow("chevron.up", enabled: place > 0) { Task { await model.moveCategory(category.id, by: -1) } }
                arrow("chevron.down", enabled: place < count - 1) { Task { await model.moveCategory(category.id, by: 1) } }
            }
            if renaming == category.id {
                TextField("Category name", text: $renameText).textFieldStyle(.plain).font(Theme.openSans(15)).focusEffectDisabled()
                    .onSubmit { commitRename(category) }
                FinanceRowButton(title: "Save") { commitRename(category) }
            } else {
                Button { renaming = category.id; renameText = category.name } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: category.name).font(Theme.openSans(15)).foregroundStyle(category.archived ? Theme.planSecondary : Theme.planText)
                        if category.archived { Text("Archived").font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Renames it")
            }
            Button { Task { await model.updateCategory(category.id) { $0.archived.toggle() } } } label: {
                Image(systemName: category.archived ? "tray.and.arrow.up" : "archivebox").frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.tap).foregroundStyle(Theme.planSecondary)
            .accessibilityLabel(category.archived ? "Restore \(category.name)" : "Archive \(category.name)")
            Button { deleting = category } label: {
                Image(systemName: "trash").frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.tap).foregroundStyle(Theme.planSecondary)
            .accessibilityLabel("Delete \(category.name)")
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
    }

    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.tap).foregroundStyle(enabled ? Theme.planSecondary : Theme.planDivider).disabled(!enabled)
        .accessibilityLabel(symbol == "chevron.up" ? "Move up" : "Move down")
    }

    private func commitRename(_ category: BudgetCategory) {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != category.name { Task { await model.updateCategory(category.id) { $0.name = name } } }
        renaming = nil
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task { await model.addCategory(BudgetCategory(name: String(name.prefix(60)), order: model.nextCategoryOrder)) }
        newName = ""
    }
}

// MARK: goals, funds and debts

private struct FinanceGoalEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let goalID: String?
    @State private var name = ""
    @State private var target = ""
    @State private var hasDate = false
    @State private var targetDate = Date()
    @State private var potID = ""
    @State private var current = ""
    @State private var status = FinanceGoal.Status.active
    @State private var notes = ""
    @State private var problem: String?
    @State private var filled = false

    var body: some View {
        PlanSheet(title: goalID == nil ? "New finance goal" : "Finance goal", saveLabel: goalID == nil ? "Add goal" : "Save goal",
                  canSave: model.canChange, isSaving: false, note: lockedNote(model), problem: problem,
                  deleteLabel: goalID == nil ? nil : "Delete goal", onDelete: {
            if let goalID { Task { await model.deleteGoal(goalID) } }; dismiss()
        }, onSave: save) {
            FinanceTextField(label: "Goal", text: $name, prompt: "Pay off a card, a $5k emergency fund…")
            LabeledField(label: "Target amount") { MoneyField(label: "Target amount", text: $target) }
            PlanDateField(label: "Target date", isSet: $hasDate, date: $targetDate)
            PlanChoiceField(label: "Track progress", choices: [""] + model.book.funds.map(\.id), selection: $potID) { id in
                id.isEmpty ? "I'll enter the amount" : "From savings fund: \(model.book.pots.first { $0.id == id }?.name ?? "a fund")"
            }
            if potID.isEmpty { LabeledField(label: "Amount so far") { MoneyField(label: "Amount so far", text: $current) } }
            LabeledField(label: "Status") {
                SegmentedChoice(choices: FinanceGoal.Status.allCases, selection: $status) { $0.rawValue.capitalized }
            }
            LabeledField(label: "Notes") {
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6).textFieldStyle(.plain).font(Theme.openSans(16))
                    .focusEffectDisabled().fieldSurface()
            }
        }
        .onAppear {
            guard !filled else { return }
            filled = true
            guard let goal = goalID.flatMap({ id in model.book.goals.first { $0.id == id } }) else { return }
            name = goal.name; target = Finance.moneyField(goal.targetCents)
            if let day = PlanDates.date(goal.targetDate) { hasDate = true; targetDate = day }
            potID = goal.savingsPotID ?? ""; current = Finance.moneyField(goal.currentCents); status = goal.status; notes = goal.notes ?? ""
        }
    }

    private func save() {
        let goalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goalName.isEmpty else { problem = "Name the goal."; return }
        guard let targetCents = Finance.parseMoney(target), targetCents > 0 else { problem = "Enter a target amount."; return }
        let typed = current.trimmingCharacters(in: .whitespaces)
        let currentCents = typed.isEmpty ? nil : Finance.parseMoney(typed)
        if potID.isEmpty, !typed.isEmpty, currentCents == nil { problem = "Enter the amount so far like 250.00."; return }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let (day, pot, chosenStatus) = (hasDate ? PlanDates.day(targetDate) : nil, potID.isEmpty ? nil : potID, status)
        let amountSoFar = pot == nil ? currentCents : nil
        let words = trimmedNotes.isEmpty ? nil : trimmedNotes
        if let goalID {
            Task {
                await model.updateGoal(goalID) {
                    $0.name = goalName; $0.targetCents = targetCents; $0.targetDate = day; $0.savingsPotID = pot
                    $0.currentCents = amountSoFar; $0.status = chosenStatus; $0.notes = words
                }
            }
        } else {
            Task { await model.addGoal(FinanceGoal(name: goalName, targetCents: targetCents, targetDate: day, savingsPotID: pot,
                                                   currentCents: amountSoFar, status: chosenStatus, notes: words)) }
        }
        dismiss()
    }
}

private struct FundEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let potID: String?
    @State private var name = ""
    @State private var target = ""
    @State private var problem: String?
    @State private var filled = false

    var body: some View {
        PlanSheet(title: potID == nil ? "New fund" : "Fund", saveLabel: potID == nil ? "Create fund" : "Save", canSave: model.canChange,
                  isSaving: false, note: lockedNote(model), problem: problem,
                  deleteLabel: potID == nil ? nil : "Delete fund", onDelete: {
            if let potID { Task { await model.deletePot(potID) } }; dismiss()
        }, onSave: save) {
            FinanceTextField(label: "Fund name", text: $name, prompt: "Emergency fund, vacation, car…")
            LabeledField(label: "Target (optional)") { MoneyField(label: "Target", text: $target, prompt: "None") }
        }
        .onAppear {
            guard !filled else { return }
            filled = true
            guard let pot = potID.flatMap({ id in model.book.pots.first { $0.id == id } }) else { return }
            name = pot.name; target = Finance.moneyField(pot.targetCents)
        }
    }

    private func save() {
        let fundName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fundName.isEmpty else { problem = "Name the fund."; return }
        let typed = target.trimmingCharacters(in: .whitespaces)
        let targetCents = typed.isEmpty ? nil : Finance.parseMoney(typed)
        if !typed.isEmpty, targetCents == nil { problem = "Enter the target like 5000.00, or leave it empty."; return }
        if let potID {
            Task { await model.updatePot(potID) { $0.name = fundName; $0.targetCents = targetCents.flatMap { $0 > 0 ? $0 : nil } } }
        } else {
            Task { await model.addPot(SavingsPot(name: fundName, targetCents: targetCents.flatMap { $0 > 0 ? $0 : nil })) }
        }
        dismiss()
    }
}

private struct DebtEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: FinanceModel
    let potID: String?
    @State private var name = ""
    @State private var principal = ""
    @State private var interest = ""
    @State private var payment = ""
    @State private var period = DebtPeriod.month
    @State private var count = ""
    @State private var problem: String?
    @State private var filled = false

    var body: some View {
        PlanSheet(title: potID == nil ? "New debt" : "Edit debt", saveLabel: potID == nil ? "Add debt" : "Save", canSave: model.canChange,
                  isSaving: false, note: lockedNote(model), problem: problem,
                  deleteLabel: potID == nil ? nil : "Delete debt", onDelete: {
            if let potID { Task { await model.deletePot(potID) } }; dismiss()
        }, onSave: save) {
            FinanceTextField(label: "Debt name", text: $name, prompt: "Credit card, car loan, student loan…")
            LabeledField(label: "Principal (what's owed)") { MoneyField(label: "Principal", text: $principal) }
            LabeledField(label: "Interest, % a year") {
                TextField("Interest", text: $interest, prompt: Text("Like 6.5").foregroundStyle(Theme.dim))
                    .textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled()
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .fieldSurface()
            }
            LabeledField(label: "Payment") { MoneyField(label: "Payment", text: $payment, prompt: "None") }
            PlanChoiceField(label: "How often a payment is due", choices: DebtPeriod.allCases, selection: $period) { $0.label }
            LabeledField(label: "Number of payments") {
                TextField("Number of payments", text: $count, prompt: Text("Like 60").foregroundStyle(Theme.dim))
                    .textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled()
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .fieldSurface()
            }
            FinanceNote(text: "Give the payment or the number of payments. The other is worked out.")
        }
        .onAppear {
            guard !filled else { return }
            filled = true
            guard let debt = potID.flatMap({ id in model.book.pots.first { $0.id == id } }) else { return }
            name = debt.name; principal = Finance.moneyField(debt.startCents)
            interest = debt.aprPct.map { $0.rounded() == $0 ? String(Int($0)) : String($0) } ?? ""
            payment = Finance.moneyField(debt.paymentCents); period = debt.paymentPeriod ?? .month
            count = debt.paymentCount.map(String.init) ?? ""
        }
    }

    /// Chronicles' readDraft: the form as the debt's fields, or what's wrong with it.
    private func save() {
        let debtName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !debtName.isEmpty else { problem = "Give the debt a name."; return }
        guard let principalCents = Finance.parseMoney(principal), principalCents > 0 else { problem = "Enter the principal, the balance owed, like 1200.00."; return }
        let rateText = interest.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        let rate = rateText.isEmpty ? nil : Double(rateText)
        if !rateText.isEmpty, !(rate.map { $0.isFinite && $0 >= 0 && $0 <= 100 } ?? false) { problem = "Enter the interest rate as a percentage a year, like 6.5."; return }
        let paymentText = payment.trimmingCharacters(in: .whitespaces)
        let paymentCents = paymentText.isEmpty ? nil : Finance.parseMoney(paymentText)
        if !paymentText.isEmpty, (paymentCents ?? 0) <= 0 { problem = "Enter the payment as an amount, like 250.00."; return }
        let countText = count.trimmingCharacters(in: .whitespaces)
        let paymentCount = countText.isEmpty ? nil : Int(countText)
        if !countText.isEmpty, !(paymentCount.map { $0 > 0 && $0 <= 1200 } ?? false) { problem = "Enter the number of payments as a whole number, like 60."; return }
        let chosenPeriod = period
        if let potID {
            Task {
                await model.updatePot(potID) {
                    $0.name = debtName; $0.startCents = principalCents; $0.aprPct = rate; $0.paymentCents = paymentCents
                    $0.paymentPeriod = chosenPeriod; $0.paymentCount = paymentCount
                }
            }
        } else {
            Task { await model.addPot(SavingsPot(name: debtName, isDebt: true, startCents: principalCents, aprPct: rate, paymentCents: paymentCents,
                                                 paymentPeriod: chosenPeriod, paymentCount: paymentCount)) }
        }
        dismiss()
    }
}
