import SwiftUI
import SmithCore

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Theme.rounded(15, .semibold)).foregroundStyle(Theme.soft).padding(.top, 34).padding(.bottom, 4) }
}
