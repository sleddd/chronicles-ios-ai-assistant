import SwiftUI

/// The head of a panel, as in Chronicles' widgets: a light icon, a thin title, anything at
/// the end, and a hairline under it (a little tighter than on a wide screen).
struct PanelHeader<Trailing: View>: View {
    let title: String
    var icon: String?
    var titleStyle: SmithTextStyle = .sectionTitle
    var iconColor: Color = Theme.accent
    var iconSize: CGFloat = 20
    var iconTitleSpacing: CGFloat = Theme.Space.medium
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: iconTitleSpacing) {
                if let icon {
                    Image(systemName: icon).font(.system(size: iconSize, weight: .light)).foregroundStyle(iconColor).accessibilityHidden(true)
                }
                SmithText(title, titleStyle).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.small)
                trailing
            }
            .padding(.vertical, Theme.Space.large)
            Hairline()
        }
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(title: String, icon: String? = nil, titleStyle: SmithTextStyle = .sectionTitle, iconColor: Color = Theme.accent, iconSize: CGFloat = 20, iconTitleSpacing: CGFloat = Theme.Space.medium) { self.init(title: title, icon: icon, titleStyle: titleStyle, iconColor: iconColor, iconSize: iconSize, iconTitleSpacing: iconTitleSpacing) { EmptyView() } }
}
