import SwiftUI
import SmithCore

/// Today's tasks, put on the screen by Smith during a review: titles only, to look over.
struct DayListCard: View {
    let sections: [DayReview.Section]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    Caption(section.title, size: 9.5)
                    ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(Theme.dim).frame(width: 4, height: 4).offset(y: -3)
                            Text(item).font(Theme.rounded(14, .regular)).foregroundStyle(Theme.soft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smithCard(radius: 18)
        .padding(.bottom, 10)
    }
}
