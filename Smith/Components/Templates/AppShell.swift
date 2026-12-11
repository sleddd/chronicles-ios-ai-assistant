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
            if app.showChat {
                ConversationScreen()
            } else {
                VStack(spacing: 0) {
                    tabScreen
                    if app.hasAI, !app.hidesMessageBar {
                        // The whole width, with the page's side margins
                        CompanionMessageBar()
                            .frame(maxWidth: .infinity)
                            .background { BarGlass() }
                    }
                    BottomTabBar(selection: app.tab, onSelect: { app.go(to: $0) },
                                 onAdd: { app.showEntryEditor = true }, onMore: { app.showMore = true })
                                                // Its buttons kept together in the middle; its glass the whole width
                        .frame(maxWidth: BottomTabBar.buttonsWidth).frame(maxWidth: .infinity)
                        .background { BarGlass().ignoresSafeArea(edges: .bottom) }
                }
            }
            if let importMessage = app.importMessage { banner(importMessage) }
        }
        .sheet(isPresented: $model.showEntryEditor) { EntryEditorView().smithSheet().environment(app) }
        .sheet(isPresented: $model.showAddTask) { AddTaskSheet().smithSheet().environment(app) }
        .sheet(isPresented: $model.showMore) { MoreMenu().smithSheet().environment(app) }
        .sheet(item: $model.openTask) { openedTask in TaskDetailSheet(taskID: openedTask.id).smithSheet().environment(app) }
        // Asked once, the first time the app is open with an AI and no voice chosen. Only
        // Continue or Skip answers it (each saves that it was asked), so it can't be swiped away
        // unanswered; locking takes the whole shell away, and it's asked again after unlocking.
        .sheet(isPresented: Binding(get: { showsVoiceStyleOnboarding }, set: { _ in })) {
            if let library = LinguisticLibrary.bundled {
                VoiceStyleOnboardingScreen(library: library, companionName: app.store.settings.name) { chosenProfileID in
                    app.finishVoiceStyleOnboarding(choosing: chosenProfileID)
                }
                .interactiveDismissDisabled()
                #if os(macOS)
                .frame(minWidth: 560, idealWidth: 680, minHeight: 640, idealHeight: 780)
                #endif
                .smithSheet()
                .environment(app)
            }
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
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
    }

    /// The voice choice shows when it's still to be asked and nothing else is open over the app.
    private var showsVoiceStyleOnboarding: Bool {
        app.needsVoiceStyleOnboarding && !app.showEntryEditor && !app.showAddTask && !app.showMore && app.openTask == nil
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
