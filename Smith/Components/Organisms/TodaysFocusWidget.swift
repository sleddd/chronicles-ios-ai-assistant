import SwiftUI
import SmithCore

/// Today's Priorities on Home, drawn like Today's Plan: the day's priorities to tick, a line
/// between each, with how many are done.
struct TodaysFocusWidget: View {
    let priorities: [PriorityList.Item]
    let isDone: (PriorityList.Item) -> Bool
    var canTick = true
    let onToggle: (PriorityList.Item) -> Void
    /// Adds a priority from the field at the foot; nil when saved, else why not.
    var onAdd: (String) async -> String? = { _ in nil }
    /// Takes a priority off the list.
    var onRemove: ((PriorityList.Item) -> Void)? = nil
    /// Starts a fresh priorities list; nil when saved, else why not. No button when nil.
    var onNewList: (() async -> String?)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Today’s Priorities") {
                TargetOutlineIcon(color: Theme.planAccent)
            } trailing: {
                HStack(spacing: 20) {
                    SmithText("\(priorities.filter(isDone).count)/\(priorities.count)", .widgetNote).lineLimit(1).fixedSize()
                    if let onNewList { NewListButton(listName: "priorities", onStart: onNewList) }
                }
            }
            DividedRows {
                ForEach(priorities, id: \.key) { priority in
                    PriorityRow(title: priority.text, isDone: isDone(priority), isEnabled: canTick, toggle: { onToggle(priority) },
                                onRemove: onRemove.map { remove in { remove(priority) } })
                }
                AddLineField(placeholder: "Add a priority", onAdd: onAdd)
            }
            .padding(.top, Metrics.dividerToRows)
        }
    }

    /// The widget's spacing, in points, measured from its design.
    enum Metrics {
        static let dividerToRows: CGFloat = 4
    }
}
