import SwiftUI

/// Settings → how the companion looks: six characters, each round or shaped. Each preview is the
/// real orb, held still; the chosen one moves. Changing the look changes nothing else.
struct SettingsAvatarCard: View {
    @Environment(AppModel.self) private var app

    /// The size of each preview, and room for its name under it.
    static let previewSize: CGFloat = 52
    static let columns = [GridItem(.adaptive(minimum: 104), spacing: Theme.Space.medium)]

    var body: some View {
        let name = app.store.settings.name
        let chosen = OrbAvatar.with(id: app.store.settings.orbAvatarID)
        GlassCard(title: "How \(name) looks") {
            Caption("\(name) behaves the same in every one of them: only the look changes.", size: 12, color: Theme.dim)
            ForEach(OrbAvatar.Form.allCases, id: \.self) { form in
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    SmithText(form.title, .caption)
                    LazyVGrid(columns: Self.columns, spacing: Theme.Space.medium) {
                        ForEach(OrbAvatar.all.filter { avatar in avatar.form == form }) { avatar in
                            AvatarChoice(avatar: avatar, isSelected: avatar == chosen) { choose(avatar) }
                        }
                    }
                }
            }
        }
    }

    private func choose(_ avatar: OrbAvatar) {
        app.store.updateSettings { settings in
            settings.orbAvatarID = avatar == .standard ? nil : avatar.id
        }
    }
}

/// One look to choose: the orb itself, and the character's name.
private struct AvatarChoice: View {
    let avatar: OrbAvatar
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: Theme.Space.tiny) {
                OrbView(mode: .idle, size: SettingsAvatarCard.previewSize, isStill: !isSelected, avatar: avatar)
                    .frame(width: SettingsAvatarCard.previewSize * 1.6, height: SettingsAvatarCard.previewSize * 1.6)
                Text(verbatim: avatar.character.title)
                    .font(Theme.rounded(13, isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Theme.teal : Theme.soft)
            }
            .padding(.vertical, Theme.Space.small)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card / 2, style: .continuous)
                .strokeBorder(isSelected ? Theme.teal.opacity(0.7) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel("\(avatar.character.title), \(avatar.form.title.lowercased())")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
