import SwiftUI
import SmithCore

/// Chronicles' chips: outlined pills 32 tall, one chosen, the chosen one in the accent (no fill).
struct EntryChips: View {
    let label: String
    let options: [KindOption]
    let selected: String?
    let onSelect: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 12) {
            ForEach(options, id: \.value) { option in
                let isChosen = option.value == selected
                Button { onSelect(option.value) } label: {
                    Text(verbatim: option.label)
                        .font(Theme.openSans(14))
                        .foregroundStyle(isChosen ? EntryStyle.accent : EntryStyle.textSoft)
                        .padding(.horizontal, 14).frame(height: 32)
                        .overlay(Capsule().strokeBorder(isChosen ? EntryStyle.accent : EntryStyle.borderCard.opacity(0.75), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label): \(option.label)")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}

/// Days of the week as seven small chips (0 = Sunday); none chosen means any day.
struct EntryWeekdays: View {
    @Binding var days: [Int]
    private static let initials = ["S", "M", "T", "W", "T", "F", "S"]
    private static let names = Calendar(identifier: .gregorian).weekdaySymbols

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<7, id: \.self) { day in
                let isChosen = days.contains(day)
                Button {
                    if isChosen { days.removeAll { $0 == day } } else { days = (days + [day]).sorted() }
                } label: {
                    Text(verbatim: Self.initials[day]).font(Theme.openSans(14))
                        .foregroundStyle(isChosen ? EntryStyle.accent : EntryStyle.textSoft)
                        .frame(width: 36, height: 32)
                        .overlay(Capsule().strokeBorder(isChosen ? EntryStyle.accent : EntryStyle.borderCard.opacity(0.75), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.names[day]).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}

/// How many times: − and + either side of the number, 1 to 35.
struct EntryCounter: View {
    let label: String
    @Binding var count: Int

    var body: some View {
        HStack(spacing: 0) {
            step("minus", "Fewer") { count = max(1, count - 1) }
            Text(verbatim: "\(count)").font(EntryStyle.body).foregroundStyle(EntryStyle.textSecondary)
                .frame(minWidth: 44).accessibilityLabel("\(label): \(count)")
            step("plus", "More") { count = min(35, count + 1) }
        }
        .frame(height: 40)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(EntryStyle.borderCard, lineWidth: 1))
    }

    private func step(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(EntryStyle.textSoft)
                .frame(width: 38, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name)
    }
}

/// Severity 1–10: a slider in the accent, with the number and its word (Mild, Moderate, Severe).
struct EntrySeverity: View {
    @Binding var severity: Int

    var body: some View {
        HStack(spacing: 16) {
            Slider(value: Binding(get: { Double(severity) }, set: { severity = Int($0.rounded()) }), in: 1...10, step: 1)
                .tint(EntryStyle.accent)
                .accessibilityLabel("Severity")
                .accessibilityValue("\(severity), \(KindForms.severityWord(severity))")
            Text(verbatim: "\(severity) · \(KindForms.severityWord(severity))")
                .font(Theme.openSans(14, weightValue: 600)).foregroundStyle(EntryStyle.accent)
                .frame(minWidth: 96, alignment: .trailing)
        }
    }
}
