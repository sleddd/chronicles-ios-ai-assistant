import SwiftUI

/// A titled panel: the header (an icon, a thin title and a note or chevron at the end) over a
/// hairline, then the content. Tapping the header can open the full screen.
struct Panel<Content: View>: View {
    let title: String
    var icon: String?
    var note: String?
    var iconColor: Color = Theme.accent
    var titleStyle: SmithTextStyle = .panelTitle
    var iconSize: CGFloat = 20
    var iconTitleSpacing: CGFloat = Theme.Space.medium
    var onOpen: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: Theme.Space.medium) { content }
                .padding(.vertical, Theme.Space.large)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .surface()
    }

    @ViewBuilder private var header: some View {
        let label = PanelHeader(title: title, icon: icon, titleStyle: titleStyle, iconColor: iconColor, iconSize: iconSize, iconTitleSpacing: iconTitleSpacing) {
            HStack(spacing: Theme.Space.small) {
                if let note { SmithText(note, .detail) }
                if onOpen != nil { Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim) }
            }
        }
        if let onOpen { Button(action: onOpen) { label }.buttonStyle(.tap) } else { label }
    }
}
