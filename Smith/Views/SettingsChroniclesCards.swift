import SwiftUI
import SmithCore

/// Settings → Chronicles: the account and its lock, the data kept here, what is kept
/// from AI, and how Smith's own records are shared between devices.
struct SettingsChroniclesCards: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        let name = store.settings.name
        SectionLabel("Chronicles")
        GlassCard { account }

        SectionLabel(app.chronicles.state == .notSetUp ? "Chronicles data" : "Backup: import an export")
        GlassCard {
            if let snap = store.snapshot {
                Text("Data as of \(snap.exportedAt.formatted(date: .abbreviated, time: .shortened))").font(Theme.rounded(14))
            } else { Text("Nothing imported yet.").foregroundStyle(Theme.dim) }
            Button("Import Chronicles export…") { app.page = .home; NotificationCenter.default.post(name: .smithImport, object: nil) }
                .buttonStyle(.plain).foregroundStyle(Theme.violet)
            Caps("In Chronicles: Settings → Data → Export All, then import the file here or share it to \(name).", size: 10, color: Theme.faint)
        }

        SectionLabel("Privacy")
        GlassCard {
            Text("What \(name) may see is set in Chronicles: Settings → In-App AI. Topics and features you keep from AI there, and entries marked Hide from AI, never reach \(name) — live or from an export.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            let hidden = app.chronicles.hiddenTopicIDs.compactMap { store.snapshot?.topics[String($0)] }.sorted()
            if app.chronicles.isUnlocked {
                Text(hidden.isEmpty ? "No topics are kept from AI." : "Kept from AI: " + hidden.joined(separator: ", "))
                    .font(Theme.rounded(13, .medium))
            }
            // What leaves the device and what never does: plain to read
            Caps("Journal entries are summarized on this device; the text is never sent. Bill amounts are never kept.", size: 10, color: Theme.dim)
        }
    }

    @ViewBuilder private var account: some View {
        let c = app.chronicles
        let s = app.store.settings
        if c.state == .notSetUp {
            Text("Connect \(s.name) to your Chronicles account: your Chronicles password unlocks it, it reads your day live, and it can log meals, doses, habits, notes, tasks and bill payments for you.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim)
            Button("Connect to Chronicles") { app.page = .home; c.beginSetup() }.buttonStyle(.plain).foregroundStyle(Theme.violet)
        } else {
            Text(s.chroniclesEmail ?? "").font(Theme.rounded(14))
            Text(c.isUnlocked ? "Unlocked\(c.lastSync.map { " · synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "")" : "Locked")
                .font(Theme.rounded(12)).foregroundStyle(c.isUnlocked ? Theme.teal : Theme.dim)
            if let e = c.lastError { Text(e).font(Theme.rounded(12)).foregroundStyle(Theme.rose) }
            if c.isUnlocked {
                HStack(spacing: 18) {
                    Button(c.syncing ? "Syncing…" : "Sync now") { Task { await c.refresh() } }.disabled(c.syncing)
                    Button("Lock and sign out") { app.page = .home; c.lock() }
                }.buttonStyle(.plain).foregroundStyle(Theme.violet)
            }
            if ChroniclesConnection.quickUnlockAvailable {
                Toggle("Unlock with \(ChroniclesConnection.biometryName)", isOn: Binding(get: { s.quickUnlock }, set: { c.setQuickUnlock($0) }))
                Caps("Locking then keeps your Chronicles session and seals it to this device’s Secure Enclave, so \(ChroniclesConnection.biometryName) can reopen it until it ends (2 hours idle, 7 days at most, or revoked in Chronicles). Off: locking ends the session and only your password unlocks.", size: 10, color: Theme.faint)
            }
            Picker("Lock after", selection: app.store.setting(\.autoLockMinutes)) {
                Text("5 minutes idle").tag(5); Text("15 minutes idle").tag(15); Text("30 minutes idle").tag(30)
                Text("2 hours idle").tag(120); Text("Only when I lock or quit").tag(0)
            }
            Button("Disconnect this device") { c.disconnect() }.buttonStyle(.plain).foregroundStyle(Theme.dim)
        }
        // Saved when they finish typing: a half-typed address is never kept or signed in to
        CommitField(title: "Server", value: s.chroniclesServer ?? ChroniclesConnection.defaultServer) { typed in
            let server = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            app.store.updateLocalSettings { $0.chroniclesServer = server.isEmpty || server == ChroniclesConnection.defaultServer ? nil : server }
        }
        .textFieldStyle(.plain).font(Theme.rounded(12)).foregroundStyle(Theme.dim).accessibilityLabel("Chronicles server")
        Caps("Your password is never stored. " + Self.keyNote(quickUnlock: s.quickUnlock)
             + " What you keep from AI in Chronicles (Settings → In-App AI) is never sent here.", size: 10, color: Theme.dim)
    }

    /// Where the Chronicles key is held, as it really is with and without quick unlock.
    static func keyNote(quickUnlock: Bool) -> String {
        quickUnlock
            ? "Your key is held in memory while unlocked; between unlocks it is sealed to this device’s Secure Enclave, for \(ChroniclesConnection.biometryName) to reopen."
            : "Your key is held in memory only while unlocked."
    }
}

/// Settings → Your devices: Smith's memories, letters and summaries live in Chronicles.
struct SettingsDevicesCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SectionLabel("Your devices")
        GlassCard {
            Text("Memories, letters and conversation summaries are kept in Chronicles, sealed with your Chronicles key, so every device you sign in on has the same ones.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Text("In Chronicles they're the topics \(SmithTopics.all.map { "“\($0)”" }.joined(separator: ", ")). You can read and edit them there too.")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if let p = app.chronicles.cloud.lastProblem {
                Text("Last sync problem: \(p)").font(Theme.rounded(12)).foregroundStyle(Theme.rose)
            }
            Button(app.chronicles.syncing ? "Syncing…" : "Sync now") { Task { await app.chronicles.refresh() } }
                .buttonStyle(.plain).foregroundStyle(Theme.violet).disabled(app.chronicles.syncing)
        }
    }
}
