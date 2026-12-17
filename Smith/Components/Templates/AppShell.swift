import SwiftUI
import UniformTypeIdentifiers
import SmithCore

/// The app once unlocked: the screen for the chosen tab, the bar along the bottom, the
/// entry editor that + opens from anywhere, and the conversation when one is going.
struct AppShell: View {
    @Environment(AppModel.self) private var app
    @State private var isImporting = false

    var body: some View {
        @Bindable var model = app
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                // (No message box along the bottom: the companion's name under its orb opens the chat)
                tabScreen
                BottomTabBar(selection: app.tab, onSelect: { app.go(to: $0) },
                             onAdd: { app.showEntryEditor = true }, onMore: { app.showMore = true })
                                            // Its buttons kept together in the middle; its glass the whole width
                    .frame(maxWidth: BottomTabBar.buttonsWidth).frame(maxWidth: .infinity)
                    .background { BarGlass().ignoresSafeArea(edges: .bottom) }
            }
            // The chat hangs under the companion's name tag, over the page
            if app.showChat { chatPanel.transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing))) }
            if let importMessage = app.importMessage { banner(importMessage) }
        }
        .sheet(isPresented: $model.showEntryEditor) { EntryEditorView().smithSheet().environment(app) }
        .sheet(isPresented: $model.showAddTask) { AddTaskSheet().smithSheet().environment(app) }
        .sheet(isPresented: $model.showMore) { MoreMenu().smithSheet().environment(app) }
        .sheet(item: $model.openTask) { openedTask in TaskDetailSheet(taskID: openedTask.id).smithSheet().environment(app) }
        .sheet(item: $model.openPlanItem) { item in PlanEditorSheet(item: item).smithSheet().environment(app) }
        // Offered once, the first time the app is open with an AI and no companion kept: getting to
        // know them (four questions), then the voice, then the look. Only finishing or Skip for now
        // answers it (each saves that it was asked), so it can't be swiped away unanswered; locking
        // takes the whole shell away, and it's offered again after unlocking.
        .sheet(isPresented: Binding(get: { showsCompanionQuestionnaire }, set: { _ in })) {
            CompanionFormationSheet(companionName: app.store.settings.name, leaveTitle: "Skip for now") { outcome in
                app.finishCompanionFormation(outcome)
            }
            .smithSheet()
            .environment(app)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { app.openURL(url) }
        }
        .alert("Older export", isPresented: Binding(get: { app.pendingOlderImport != nil }, set: { if !$0 { app.pendingOlderImport = nil } })) {
            Button("Import anyway") { if let olderExport = app.pendingOlderImport { app.importFile(olderExport, allowOlder: true) } }
            Button("Skip", role: .cancel) { app.pendingOlderImport = nil }
        } message: { Text("This export is older than the data Smith already has. Import it anyway?") }
        .alert("Delete the export file?", isPresented: Binding(get: { app.deleteSourceOffer != nil }, set: { if !$0 { app.deleteSourceOffer = nil } })) {
            Button("Delete", role: .destructive) { if let exportFile = app.deleteSourceOffer { app.deleteSource(exportFile) } }
            Button("Keep it", role: .cancel) { app.deleteSourceOffer = nil }
        } message: { Text("Smith has what it needs. The export is an unencrypted copy of your Chronicles data.") }
        .onReceive(NotificationCenter.default.publisher(for: .smithImport)) { _ in isImporting = true }
        .background {
            // Esc: stop and start again
            Button("") { app.stopAll() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
        // Fresh from Chronicles: what it says now wins over what was ticked here
        .onChange(of: app.store.snapshot?.exportedAt) { app.ticker.clear() }
        .animation(.easeOut(duration: 0.18), value: app.showChat)
        .animation(.easeOut(duration: 0.2), value: app.chatFullScreen)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
    }

    /// The chat panel, its top right corner under the name tag's right end (kept on screen), as tall
    /// as there is room for above the bar along the bottom. A tap outside it closes it.
    @ViewBuilder private var chatPanel: some View {
        if app.chatFullScreen {
            CompanionChatPanel().background(ScreenBackground())
        } else {
            hangingChatPanel
        }
    }

    private var hangingChatPanel: some View {
        GeometryReader { proxy in
            let shell = proxy.frame(in: .global)
            let tag = app.nameTagFrame
            let margin: CGFloat = 12
            let width = min(CompanionChatPanel.preferredWidth, shell.width - margin * 2)
            // The tag in the shell's own coordinates (none measured yet: the top right corner)
            let tagBottom = tag == .zero ? 60 : tag.maxY - shell.minY + 26
            let tagRight = tag == .zero ? shell.width - margin : tag.maxX - shell.minX
            let left = min(max(margin, tagRight - width), shell.width - margin - width)
            let height = max(260, min(620, shell.height - tagBottom - 110))
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001).onTapGesture { app.leaveConversationOpen() }
                    .accessibilityHidden(true)
                CompanionChatPanel()
                    .frame(width: width, height: height)
                    .offset(x: left, y: tagBottom)
            }
        }
    }

    /// The questionnaire shows when it's still to be offered and nothing else is open over the app.
    private var showsCompanionQuestionnaire: Bool {
        app.needsCompanionQuestionnaire && !app.showEntryEditor && !app.showAddTask && !app.showMore && app.openTask == nil && app.openPlanItem == nil
    }

    @ViewBuilder private var tabScreen: some View {
        @Bindable var model = app
        // One path for whichever tab shows, so More can open any screen within one
        switch app.tab {
        case .home: NavigationStack(path: $model.navigationPath) { DashboardScreen().routes() }
        case .journal: NavigationStack(path: $model.navigationPath) { JournalScreen().routes() }
        case .health: NavigationStack(path: $model.navigationPath) { HealthScreen().routes() }
        case .more: NavigationStack(path: $model.navigationPath) { SettingsScreen(showsBack: false).routes() }
        }
    }

    private func banner(_ message: String) -> some View {
        VStack {
            Spacer()
            Text(message).font(Theme.openSans(13)).padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 110)
                .onTapGesture { app.importMessage = nil }
                .accessibilityAddTraits(.isButton).accessibilityHint("Dismisses this message")
                .task(id: message) { try? await Task.sleep(for: .seconds(6)); if app.importMessage == message { app.importMessage = nil } }
        }
    }
}
