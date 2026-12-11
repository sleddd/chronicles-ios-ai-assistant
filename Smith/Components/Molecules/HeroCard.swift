import SwiftUI

/// A feature card: a mark, a title and a line, on a glowing or plain surface.
struct HeroCard<Mark: View>: View {
    let title: String
    var subtitle: String?
    var glows = false
    var showsChevron = false
    @ViewBuilder var mark: Mark

    var body: some View {
        HStack(spacing: Theme.Space.large) {
            mark
            VStack(alignment: .leading, spacing: 4) {
                SmithText(title, .heroTitle)
                if let subtitle { SmithText(subtitle, .detail, color: Theme.soft).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            if showsChevron { Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.dim) }
        }
        .padding(Theme.Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(glows: glows)
        .accessibilityElement(children: .combine)
    }
}
