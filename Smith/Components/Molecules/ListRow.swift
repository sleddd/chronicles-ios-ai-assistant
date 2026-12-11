import SwiftUI

/// What stands at the end of a row.
enum RowAccessory {
    case none
    case chevron
    case count(Int)
    case check
    /// A teal dot, filled when `isOn`, and a check when it is the chosen one.
    case dotAndCheck(isOn: Bool, isChosen: Bool)
    case dot(isOn: Bool)
    case text(String)
}

/// One row: a leading mark, a title with a line under it, and an accessory at the end.
struct ListRow<Leading: View>: View {
    let title: String
    var detail: String?
    var accessory: RowAccessory = .chevron
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.large) {
            leading.frame(minWidth: 28)
            VStack(alignment: .leading, spacing: 6) {
                SmithText(title, .rowTitle)
                if let detail { SmithText(detail, .detail).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: Theme.Space.small)
            accessoryView.frame(minHeight: 28)
        }
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var accessoryView: some View {
        switch accessory {
        case .none: EmptyView()
        case .chevron: Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.dim)
        case .count(let count): HStack(spacing: Theme.Space.small) { CountBadge(count: count); Image(systemName: "chevron.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.dim) }
        case .check: Image(systemName: "checkmark").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent)
        case .dotAndCheck(let isOn, let isChosen):
            HStack(spacing: Theme.Space.medium) {
                StatusDot(isOn: isOn)
                if isChosen { Image(systemName: "checkmark").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent) }
            }
        case .dot(let isOn): StatusDot(isOn: isOn)
        case .text(let words): SmithText(words, .detail)
        }
    }
}

extension ListRow where Leading == AccentIcon {
    /// The usual row: a teal line icon at the start.
    init(icon: String, title: String, detail: String? = nil, accessory: RowAccessory = .chevron) {
        self.init(title: title, detail: detail, accessory: accessory) { AccentIcon(systemName: icon) }
    }
}

/// A row that opens another screen.
struct LinkRow<Leading: View>: View {
    let route: Route
    let title: String
    var detail: String?
    var accessory: RowAccessory = .chevron
    @ViewBuilder var leading: Leading

    var body: some View {
        NavigationLink(value: route) {
            ListRow(title: title, detail: detail, accessory: accessory) { leading }
        }
        .buttonStyle(.tap)
    }
}

extension LinkRow where Leading == AccentIcon {
    init(_ route: Route, icon: String, title: String, detail: String? = nil, accessory: RowAccessory = .chevron) {
        self.init(route: route, title: title, detail: detail, accessory: accessory) { AccentIcon(systemName: icon) }
    }
}

/// A row that does something when tapped.
struct ActionRow<Leading: View>: View {
    let title: String
    var detail: String?
    var accessory: RowAccessory = .chevron
    let action: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        Button(action: action) { ListRow(title: title, detail: detail, accessory: accessory) { leading } }
            .buttonStyle(.tap)
    }
}

extension ActionRow where Leading == AccentIcon {
    init(icon: String, title: String, detail: String? = nil, accessory: RowAccessory = .chevron, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, accessory: accessory, action: action) { AccentIcon(systemName: icon) }
    }
}
