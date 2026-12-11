import SwiftUI

/// The main action on a screen: a wide, flat teal pill.
struct PrimaryButton: View {
    let title: String
    var systemImage: String?
    var isBusy = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.medium) {
                if isBusy { ProgressView().controlSize(.small) }
                else if let systemImage { Image(systemName: systemImage).font(.system(size: 18, weight: .light)) }
                Text(verbatim: title).font(Theme.openSans(18, .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 56)
            .background(Theme.accentDeep, in: Capsule())
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.tap)
        .disabled(isBusy)
    }
}
