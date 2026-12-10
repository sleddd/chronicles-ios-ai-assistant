import SwiftUI
import SmithCore

/// Smith is locked: your Chronicles password unlocks it (and your code, with 2FA).
/// Nothing that opens your journal is kept while locked.
struct LockView: View {
    @Environment(AppModel.self) private var app
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @FocusState private var focus: Field?
    @Environment(\.scenePhase) private var scenePhase
    /// Face ID / Touch ID is offered by itself once each time this screen shows.
    @State private var offeredQuickUnlock = false
    enum Field { case email, password, code }
    var compact = false

    var body: some View {
        let chronicles = app.chronicles
        ZStack {
            GlowBackground()
            VStack(spacing: 22) {
                Spacer()
                OrbView(mode: chronicles.state == .unlocking ? .thinking : .idle, size: compact ? 64 : 84)
                Text(app.store.settings.chroniclesEmail == nil ? "Connect to Chronicles" : "Unlock \(app.store.settings.name)")
                    .font(Theme.rounded(compact ? 24 : 30)).foregroundStyle(Theme.text)
                Text(chronicles.state == .needsCode ? "Enter the code from your authenticator app."
                     : "Sign in with your Chronicles password. " + SettingsChroniclesCards.keyNote(quickUnlock: app.store.settings.quickUnlock))
                    .font(Theme.rounded(14)).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding(.horizontal, 30)

                VStack(spacing: 12) {
                    if chronicles.state == .needsCode {
                        field(.code) { TextField("", text: $code, prompt: Text("123456").foregroundStyle(Theme.faint))
                            .textContentType(.oneTimeCode).focused($focus, equals: .code).onSubmit(submitCode) }
                        HStack(spacing: 16) {
                            Button("Back") { chronicles.cancelCode() }.buttonStyle(.tap).foregroundStyle(Theme.dim)
                            Button("Unlock", action: submitCode).buttonStyle(.tap).foregroundStyle(Theme.violet)
                        }.font(Theme.rounded(15, .medium))
                    } else {
                        field(.email) { TextField("", text: $email, prompt: Text("Email").foregroundStyle(Theme.faint))
                            .textContentType(.username).focused($focus, equals: .email)
                            #if os(iOS)
                            .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                            #endif
                        }
                        field(.password) { SecureField("", text: $password, prompt: Text("Chronicles password").foregroundStyle(Theme.faint))
                            .textContentType(.password).focused($focus, equals: .password).onSubmit(submit) }
                        if app.store.settings.quickUnlock && ChroniclesConnection.hasQuickUnlock {
                            Button { Task { await chronicles.quickUnlock() } } label: {
                                Label("Unlock with \(ChroniclesConnection.biometryName)", systemImage: "touchid")
                                    .font(Theme.rounded(15, .medium)).foregroundStyle(Theme.violet)
                            }.buttonStyle(.tap).disabled(chronicles.state == .unlocking)
                        }
                        Button(action: submit) {
                            HStack { if chronicles.state == .unlocking { ProgressView().controlSize(.small) }; Text("Unlock") }
                                .font(Theme.rounded(16, .medium)).padding(.horizontal, 30).padding(.vertical, 11)
                                .background(LinearGradient(colors: [Theme.violet, Theme.magenta.opacity(0.8)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                        }
                        .buttonStyle(.tap).disabled(chronicles.state == .unlocking || email.isEmpty || password.isEmpty)
                    }
                    if let lastError = chronicles.lastError { Text(lastError).font(Theme.rounded(13)).foregroundStyle(Theme.rose).multilineTextAlignment(.center) }
                }
                .frame(maxWidth: 340)

                if app.store.settings.chroniclesEmail == nil {
                    Text("Smith works with your Chronicles account. First switch on the Chronicles AI app in Chronicles: Settings → In-App AI.")
                        .font(Theme.rounded(12)).foregroundStyle(Theme.faint).multilineTextAlignment(.center).padding(.horizontal, 30)
                }
                Spacer()
            }
            .padding(24)
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            email = app.store.settings.chroniclesEmail ?? ""
            offerQuickUnlock()
            // The keyboard only when there is no Face ID / Touch ID to wait for: the two
            // asking at once leaves the fields without the keyboard
            if !offeredQuickUnlock { focus = email.isEmpty ? .email : .password }
        }
        .onChange(of: scenePhase) { _, _ in offerQuickUnlock() }
        .onChange(of: chronicles.state) { _, newState in
            if newState == .needsCode { focus = .code }
            if newState == .unlocked { password = ""; code = "" }
        }
    }

    /// A field in its capsule. A touch anywhere on the capsule starts typing in it, not
    /// only a touch on the line of text itself.
    private func field<Content: View>(_ which: Field, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .textFieldStyle(.plain).font(Theme.rounded(16)).foregroundStyle(Theme.soft)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(Color.black.opacity(0.6), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.08)))
            .contentShape(Capsule())
            .onTapGesture { focus = which }
    }

    /// Face ID / Touch ID straight away when it's set up, but only once Smith is in front:
    /// asked for while the window is still opening, the system's prompt can be lost.
    private func offerQuickUnlock() {
        let chronicles = app.chronicles
        guard !offeredQuickUnlock, scenePhase == .active, chronicles.state == .locked,
              app.store.settings.quickUnlock, ChroniclesConnection.hasQuickUnlock else { return }
        offeredQuickUnlock = true
        Task { await chronicles.quickUnlock() }
    }

    private func submit() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces), enteredPassword = password
        guard !trimmedEmail.isEmpty, !enteredPassword.isEmpty else { return }
        Task { await app.chronicles.unlock(email: trimmedEmail, password: enteredPassword) }
    }

    private func submitCode() {
        let trimmedCode = code.trimmingCharacters(in: .whitespaces)
        guard !trimmedCode.isEmpty else { return }
        Task { await app.chronicles.submitCode(trimmedCode) }
    }
}
