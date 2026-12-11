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
            NightBackground()
            GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    OrbView(mode: chronicles.state == .unlocking ? .thinking : .idle, size: compact ? 56 : 74)
                        .frame(width: compact ? 56 : 74, height: compact ? 56 : 74)
                    Text(app.store.settings.chroniclesEmail == nil ? "Connect to Chronicles" : "Unlock \(app.store.settings.name)")
                        .font(Theme.workSans(compact ? 28 : 38, .thin)).foregroundStyle(Theme.planText)
                        .multilineTextAlignment(.center)
                        .padding(.top, compact ? 22 : 34)
                    // Only while a code is asked for: what to type
                    if chronicles.state == .needsCode {
                        Text(verbatim: "Enter the code from your authenticator app.")
                            .font(Theme.openSans(compact ? 14 : 16)).foregroundStyle(Theme.lockBody).lineSpacing(5)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 340)
                            .padding(.top, 14)
                    }

                    VStack(spacing: 14) {
                        if chronicles.state == .needsCode {
                            OutlineField(onTap: { focus = .code }) {
                                TextField("", text: $code, prompt: Text("123456").foregroundStyle(Theme.planSecondary))
                                    .textContentType(.oneTimeCode).focused($focus, equals: .code).onSubmit(submitCode)
                            }
                            GlowButton(title: "Unlock", isBusy: chronicles.state == .unlocking, isEnabled: !code.isEmpty, action: submitCode)
                                .padding(.top, 18)
                            Button("Back") { chronicles.cancelCode() }.buttonStyle(.tap)
                                .font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).padding(.top, 6)
                        } else {
                            OutlineField(onTap: { focus = .email }) {
                                TextField("", text: $email, prompt: Text("Email address").foregroundStyle(Theme.planSecondary))
                                    .textContentType(.username).focused($focus, equals: .email)
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                                    #endif
                            }
                            OutlineField(onTap: { focus = .password }) {
                                SecureField("", text: $password, prompt: Text("Chronicles password").foregroundStyle(Theme.planSecondary))
                                    .textContentType(.password).focused($focus, equals: .password).onSubmit(submit)
                            }
                            // Face ID / Touch ID opens the account it was set up for, and only while that's the email here
                            if app.store.settings.quickUnlock && ChroniclesConnection.hasQuickUnlock && isQuickUnlockAccount {
                                Button { Task { await chronicles.quickUnlock(for: email) } } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: ChroniclesConnection.biometryName == "Face ID" ? "faceid" : "touchid").font(.system(size: 24, weight: .light))
                                        Text(verbatim: "Unlock with \(ChroniclesConnection.biometryName)").font(Theme.workSans(19, .thin))
                                    }
                                    .foregroundStyle(Theme.linkCyan)
                                }
                                .buttonStyle(.tap).disabled(chronicles.state == .unlocking)
                                .padding(.top, 22)
                            }
                            GlowButton(title: "Unlock", isBusy: chronicles.state == .unlocking,
                                       isEnabled: chronicles.state != .unlocking && !email.isEmpty && !password.isEmpty, action: submit)
                                .padding(.top, 26)
                        }
                        if let lastError = chronicles.lastError {
                            Text(lastError).font(Theme.openSans(14)).foregroundStyle(Theme.rose).multilineTextAlignment(.center).padding(.top, 8)
                        }
                    }
                    .frame(maxWidth: 310)
                    .padding(.top, compact ? 24 : 40)

                    if app.store.settings.chroniclesEmail == nil {
                        Text("Smith works with your Chronicles account. First switch on the Chronicles AI app in Chronicles: Settings → In-App AI.")
                            .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).lineSpacing(3)
                            .multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 28)
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 32)
                // Centred in the window, and scrolling only when it doesn't fit
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
            }
            .scrollIndicators(.hidden)
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            // The account last used, unless something is already typed
            if email.isEmpty { email = app.store.settings.chroniclesEmail ?? "" }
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

    /// Face ID / Touch ID straight away when it's set up, but only once Smith is in front:
    /// asked for while the window is still opening, the system's prompt can be lost.
    private func offerQuickUnlock() {
        let chronicles = app.chronicles
        guard !offeredQuickUnlock, scenePhase == .active, chronicles.state == .locked,
              app.store.settings.quickUnlock, ChroniclesConnection.hasQuickUnlock, isQuickUnlockAccount else { return }
        offeredQuickUnlock = true
        Task { await chronicles.quickUnlock(for: email) }
    }

    /// The email typed is the account Face ID / Touch ID was set up for.
    private var isQuickUnlockAccount: Bool {
        guard let account = app.store.settings.chroniclesEmail else { return false }
        return ChroniclesConnection.sameAccount(email, account)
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
