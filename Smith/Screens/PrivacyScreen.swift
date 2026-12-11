import SwiftUI
import SmithCore

/// Privacy & Ownership: what protects your information, where it goes, and how to take it back.
struct PrivacyScreen: View {
    @Environment(AppModel.self) private var app
    @State private var confirmRemoveChronicles = false
    @State private var confirmErase = false

    var body: some View {
        let settings = app.store.settings
        let companion = CompanionName.resolved(settings.name)
        let provider = APIKeys.provider(settings)
        ScreenTemplate(title: "Privacy & Ownership", showsBack: true) {
            VStack(spacing: Theme.Space.medium) {
                Image(systemName: "lock").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(Theme.accent)
                SmithText("Your Information. Your Control.", .heroTitle).multilineTextAlignment(.center)
                SmithText("Chronicles is built for personal ownership, portability, and long-term use.", .detail, color: Theme.soft).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(Theme.Space.extraLarge).surface()

            RowGroup {
                ListRow(icon: "lock.doc", title: "Encryption", detail: "Chronicles data is sealed with AES-256 before it leaves your device", accessory: .check)
                ListRow(icon: "key", title: "Your Keys", detail: "\(Keychain.storageDescription). Never synced.", accessory: .check)
                ListRow(icon: "internaldrive", title: "On This Device", detail: "What \(companion) keeps here is encrypted, and goes when you erase it", accessory: .check)
                ListRow(icon: "paperplane", title: "Where It Goes", detail: "What you say to \(companion) goes to \(provider.company), under its own terms", accessory: .none)
            }

            RowGroup(title: "Account", icon: "person.crop.circle") {
                ActionRow(icon: "lock", title: "Lock \(companion)", detail: "The key leaves memory until you unlock", accessory: .none) { app.chronicles.lock() }
                ActionRow(icon: "rectangle.portrait.and.arrow.right", title: "Sign out of Chronicles", accessory: .none) { app.chronicles.signOut() }
                ActionRow(icon: "trash", title: "Remove Chronicles data from this device", detail: "\(companion)’s own memory and letters stay", accessory: .none) { confirmRemoveChronicles = true }
                ActionRow(icon: "xmark.bin", title: "Erase everything \(companion) stores here", accessory: .none) { confirmErase = true }
            }
        }
        .removeChroniclesAlert(isPresented: $confirmRemoveChronicles)
        .alert("Erase everything?", isPresented: $confirmErase) {
            Button("Erase", role: .destructive) {
                // Signed out first, so nothing is synced back onto the device just erased
                app.chronicles.disconnect()
                app.startOver()
                app.store.eraseAll()
                app.brain.refreshHeadline()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deletes \(companion)’s data on this device: Chronicles data, journal summaries, what \(companion) knows about you, conversation summaries, letters and settings.") }
    }
}
