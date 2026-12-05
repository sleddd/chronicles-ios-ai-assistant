import SwiftUI
import UniformTypeIdentifiers
import SmithCore

/// One screen, almost nothing on it.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var importing = false
    @State private var confirmRemoveChronicles = false
    /// The device's text size: a change redraws the screen at the new size.
    @Environment(\.dynamicTypeSize) private var typeSize
    var compact = false

    var body: some View {
        let brain = app.brain
        ZStack {
            GlowBackground()
            VStack(spacing: 0) {
                topBar
                if app.page != .home {
                    pageContent
                } else if app.showChat {
                    ChatView(sidePadding: sidePadding + (compact ? 2 : 14))
                } else {
                    Spacer(minLength: 12)
                    let listening = app.voice.state == .listening
                    VStack(spacing: 22) {
                        if listening {
                            HStack(spacing: 10) {
                                Circle().fill(Theme.teal).frame(width: 8, height: 8)
                                Text("Listening").font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.text)
                            }
                            .padding(.horizontal, 18).padding(.vertical, 9)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            .transition(.opacity)
                        }
                        Text(brain.headline)
                            .font(Theme.rounded(compact ? 24 : 38))
                            .frame(maxWidth: 900)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Theme.text.opacity(listening ? 0.4 : 1))
                            .animation(.easeInOut(duration: 0.3), value: listening)
                            .padding(.horizontal, 28)
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.6), value: brain.headline)
                        // The greeting and the orb sit together in the middle
                        orbBlock.padding(.top, 18)
                    }
                    Spacer(minLength: 12)
                }
                if app.page == .home {
                    if app.showChat {
                        // The fixed part under the chat: a hairline on top sets it apart from the bubbles
                        VStack(spacing: 0) {
                            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
                                .frame(maxWidth: Self.contentWidth).padding(.horizontal, sidePadding)
                            notice.padding(.top, 12)
                            inputArea
                        }
                    } else {
                        inputArea
                    }
                }
            }
            if let msg = app.importMessage { banner(msg) }
        }
        .id(typeSize)
        .environment(\.colorScheme, .dark)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { app.openURL(url) }
        }
        .alert("Older export", isPresented: Binding(get: { app.pendingOlderImport != nil }, set: { if !$0 { app.pendingOlderImport = nil } })) {
            Button("Import anyway") { if let u = app.pendingOlderImport { app.importFile(u, allowOlder: true) } }
            Button("Skip", role: .cancel) { app.pendingOlderImport = nil }
        } message: { Text("This export is older than the data Smith already has. Import it anyway?") }
        .alert("Delete the export file?", isPresented: Binding(get: { app.deleteSourceOffer != nil }, set: { if !$0 { app.deleteSourceOffer = nil } })) {
            Button("Delete", role: .destructive) { if let u = app.deleteSourceOffer { app.deleteSource(u) } }
            Button("Keep it", role: .cancel) { app.deleteSourceOffer = nil }
        } message: { Text("Smith has what it needs. The export is an unencrypted copy of your Chronicles data.") }
        .onReceive(NotificationCenter.default.publisher(for: .smithImport)) { _ in importing = true }
        .removeChroniclesAlert(isPresented: $confirmRemoveChronicles)
        .background {
            // Esc: stop and start again
            Button("") { app.stopAll() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    /// Letters, Goals, Me, Today's details and Settings: full-width pages under the tabs.
    @ViewBuilder private var pageContent: some View {
        Group {
            switch app.page {
            case .letters: LettersView(compact: compact)
            case .today: TodaySheet()
            case .goals: GoalsSheet()
            case .reminders: RemindersView()
            case .me: AboutYouView()
            case .settings: SettingsView()
            case .home: EmptyView()
            }
        }
        .environment(\.pageClose, { app.page = .home })
        .frame(maxWidth: Self.contentWidth)
        .padding(.horizontal, sidePadding).padding(.top, compact ? 14 : 26).padding(.bottom, compact ? 12 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func send() { app.sendDraft() }

    // MARK: top

    /// Content width, shared by the top row, the stats card and the typing box so their edges line up.
    static let contentWidth: CGFloat = 1040
    private var sidePadding: CGFloat { compact ? 18 : 40 }

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                tabs
                Spacer(minLength: 8)
                if app.showChat {
                    Button { app.startOver() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.tap).foregroundStyle(Theme.dim)
                    .help("Start over: clear this chat. Nothing from it is kept.").accessibilityLabel("Start over")
                    Button { app.endConversation() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.tap).foregroundStyle(Theme.dim)
                    .help("Done: close this chat").accessibilityLabel("Done")
                        .padding(.trailing, 6)
                }
                chroniclesPill
                gearMenu
            }
            // Room under the tabs, then a hairline that sets them apart from the page
            .padding(.bottom, compact ? 20 : 30)
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
        }
        .frame(maxWidth: Self.contentWidth)
        .padding(.horizontal, sidePadding).padding(.top, compact ? 12 : 22)
        .frame(maxWidth: .infinity)
    }

    /// Home is the greeting and the character; Today, Reminders and Letters open as pages.
    /// Goals and Me are under the settings wheel.
    private var tabs: some View {
        HStack(spacing: compact ? 16 : 30) {
            tab("Home", selected: app.page == .home) { app.page = .home }
            tab("Today", selected: app.page == .today) { app.page = .today }
            tab("Reminders", selected: app.page == .reminders) { app.page = .reminders }
            tab("Letters", selected: app.page == .letters) { app.page = .letters }
        }
    }

    private func tab(_ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Theme.rounded(compact ? 14 : 16, .medium))
                    .foregroundStyle(selected ? Theme.text : Theme.dim)
                Capsule().fill(selected ? Theme.teal : .clear).frame(height: 2.5)
            }
            .fixedSize()
            .padding(.top, 10)
        }
        .buttonStyle(.tap)
    }

    private var chroniclesPill: some View {
        let connected = app.chronicles.isUnlocked
        return Button {
            if connected { app.page = .settings } else { app.chronicles.beginSetup() }
        } label: {
            // Just the book and a dot: teal when connected
            HStack(spacing: 8) {
                Image(systemName: "book.closed").foregroundStyle(Theme.teal)
                Circle().fill(connected ? Theme.teal : Theme.faint).frame(width: 7, height: 7)
            }
            .font(.system(size: compact ? 14 : 17))
            .padding(.horizontal, 14).frame(height: compact ? 36 : 44)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.13)))
        }
        .buttonStyle(.tap)
        .help(connected ? "Chronicles connected" : "Connect to Chronicles")
        .accessibilityLabel(connected ? "Chronicles connected" : "Connect to Chronicles")
    }

    /// Settings, the data (import, sync) and the account (lock, sign out).
    private var gearMenu: some View {
        Menu {
            Button { app.page = .goals } label: { Label("Goals", systemImage: "flag") }
            Button { app.page = .me } label: { Label("Me", systemImage: "person") }
            Divider()
            Button { app.page = .settings } label: { Label("Settings", systemImage: "gearshape") }
            Toggle(isOn: Binding(get: { app.store.settings.muted }, set: { app.setMuted($0) })) {
                Label("Mute \(app.store.settings.name) (text only)", systemImage: "speaker.slash")
            }
            Divider()
            Button { importing = true } label: { Label("Import now", systemImage: "square.and.arrow.down") }
            Button { Task { await app.chronicles.refresh() } } label: {
                Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
            }
            if app.chronicles.isUnlocked {
                // When it last worked, or why it didn't
                Text(app.chronicles.syncStatus)
            }
            Divider()
            Button { app.chronicles.lock() } label: { Label("Lock", systemImage: "lock") }
            Button { app.chronicles.signOut() } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
            Divider()
            Button(role: .destructive) { confirmRemoveChronicles = true } label: {
                Label("Remove Chronicles data…", systemImage: "trash")
            }
        } label: {
            Image(systemName: "gearshape").font(.system(size: compact ? 15 : 18)).foregroundStyle(Theme.soft)
                .frame(width: compact ? 36 : 44, height: compact ? 36 : 44)
                .background(Color.black.opacity(0.25), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.13)))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Goals, Me, settings and account")
        .accessibilityLabel("Goals, Me, settings and account")
    }

    // MARK: orb and corners

    /// The orb in the middle of the home screen, and any notice under it. (In a chat
    /// the orb sits in the typing box instead.)
    private var orbBlock: some View {
        VStack(spacing: 6) {
            TalkOrb(size: compact ? 80 : 112)
            notice
        }
    }

    @ViewBuilder private var notice: some View {
        if let notice = app.safety.notice {
            Text(notice).font(Theme.rounded(12)).foregroundStyle(Theme.amber).multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
    }

    /// The typing box at the bottom.
    private var inputArea: some View {
        VStack(spacing: 6) {
            InputBar(text: Bindable(app).draft, prompt: askPrompt, sidePadding: sidePadding, showsMic: app.showChat) { send() }
                .padding(.top, app.showChat ? 12 : 22)
            Color.clear.frame(height: compact ? 12 : 22)
        }
    }

    /// "Ask Smith", with whatever name they gave him.
    private var askPrompt: String {
        let name = app.store.settings.name.trimmingCharacters(in: .whitespaces)
        return "Ask \(name.isEmpty ? "Smith" : name)"
    }

    private func banner(_ msg: String) -> some View {
        VStack {
            Spacer()
            Text(msg).font(Theme.rounded(13, .regular)).padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 150)
                .onTapGesture { app.importMessage = nil }
                .accessibilityAddTraits(.isButton).accessibilityHint("Dismisses this message")
                .task(id: msg) { try? await Task.sleep(for: .seconds(6)); if app.importMessage == msg { app.importMessage = nil } }
        }
    }
}

extension Notification.Name {
    static let smithImport = Notification.Name("smith.import")
    static let smithTalk = Notification.Name("smith.talk")
}
