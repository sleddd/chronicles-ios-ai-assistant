import SwiftUI

/// Chronicles' When box: a date and a time side by side in one outlined box, a fine line between
/// them, each 50 tall. Kept as Chronicles keeps them ("2026-12-10", "14:30"); empty until picked,
/// and each can be cleared. A date alone, a time alone, or both.
struct EntryDateTimeField: View {
    let label: String
    var day: Binding<String>?
    var time: Binding<String>?

    static let dayFormat = fixedFormat("yyyy-MM-dd")
    static let timeFormat = fixedFormat("HH:mm")

    private static func fixedFormat(_ pattern: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter
    }

    var body: some View {
        HStack(spacing: 0) {
            if let day {
                part(text: day, format: Self.dayFormat, components: .date, empty: "Date", symbol: "calendar")
                    .frame(maxWidth: .infinity)
            }
            if let time {
                if day != nil { Rectangle().fill(EntryStyle.borderCard).frame(width: 1) }
                part(text: time, format: Self.timeFormat, components: .hourAndMinute, empty: "Time", symbol: "clock")
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 50)
        .overlay(RoundedRectangle(cornerRadius: EntryStyle.boxRadius, style: .continuous).strokeBorder(EntryStyle.borderCard, lineWidth: 1))
        .frame(maxWidth: day != nil && time != nil ? 420 : 260, alignment: .leading)
    }

    @ViewBuilder
    private func part(text: Binding<String>, format: DateFormatter, components: DatePickerComponents, empty: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            if let date = format.date(from: text.wrappedValue) {
                DatePicker("\(label) \(empty.lowercased())",
                           selection: Binding(get: { date }, set: { text.wrappedValue = format.string(from: $0) }),
                           displayedComponents: components)
                    .labelsHidden().datePickerStyle(.compact).tint(EntryStyle.accent)
                Spacer(minLength: 0)
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundStyle(EntryStyle.textMuted)
                }
                .buttonStyle(.plain).accessibilityLabel("Clear \(label.lowercased()) \(empty.lowercased())")
            } else {
                Button { text.wrappedValue = format.string(from: Self.suggested(components)) } label: {
                    HStack {
                        Text(verbatim: empty).font(EntryStyle.body).foregroundStyle(EntryStyle.textHint)
                        Spacer(minLength: 0)
                        Image(systemName: symbol).font(.system(size: 14, weight: .light)).foregroundStyle(EntryStyle.textMuted)
                    }
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Add \(label.lowercased()) \(empty.lowercased())")
            }
        }
        .padding(.horizontal, 16)
    }

    /// Today, or the next quarter hour (Chronicles' times step by 15 minutes).
    private static func suggested(_ components: DatePickerComponents) -> Date {
        guard components == .hourAndMinute else { return Date() }
        let calendar = Calendar.current
        let minute = calendar.component(.minute, from: Date())
        let rounded = calendar.date(byAdding: .minute, value: (15 - minute % 15) % 15, to: Date()) ?? Date()
        return calendar.date(bySetting: .second, value: 0, of: rounded) ?? rounded
    }
}

/// Times of day (a medication's reminders): each its own box with a ×, then "+ Add a time".
struct EntryTimesField: View {
    @Binding var times: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(times.indices, id: \.self) { index in
                EntryDateTimeField(label: "Reminder \(index + 1)",
                                   time: Binding(get: { times.indices.contains(index) ? times[index] : "" },
                                                 set: { newTime in
                                                     guard times.indices.contains(index) else { return }
                                                     if newTime.isEmpty { times.remove(at: index) } else { times[index] = newTime }
                                                 }))
            }
            Button { times.append("12:00") } label: {
                Label("Add a time", systemImage: "plus").font(Theme.openSans(15)).foregroundStyle(EntryStyle.textMuted)
            }
            .buttonStyle(.plain)
        }
    }
}
