import SwiftUI
import SmithCore

/// Crisis resources, the same lines Chronicles shows (CrisisCard.tsx): one-tap
/// call, text and chat. Eating-disorder risk puts that helpline first; an
/// urgent sign puts 911 first.
struct ResourcesCard: View {
    @Environment(AppModel.self) private var app
    var kind: RiskKind?
    var urgent = false
    /// One line, for the top of the chat once it goes on.
    var compact = false

    private struct Line: Identifiable {
        let id: String; let name: String; let detail: String; let actions: [(label: String, url: String)]
    }

    private static let emergency = Line(id: "emergency", name: "In danger right now", detail: "",
                                        actions: [("Call 911", "tel:911")])
    private static let lifeline = Line(id: "lifeline", name: "988 Suicide & Crisis Lifeline", detail: "Free, 24 hours a day",
                                       actions: [("Call 988", "tel:988"), ("Text 988", "sms:988"), ("Chat online", "https://988lifeline.org/chat/")])
    private static let textLine = Line(id: "text", name: "Crisis Text Line", detail: "Free, 24 hours a day",
                                       actions: [("Text HOME to 741741", "sms:741741&body=HOME")])
    private static let eating = Line(id: "eating", name: "National Alliance for Eating Disorders", detail: "Mon–Fri, 9 a.m.–7 p.m. Eastern",
                                     actions: [("Call 866-662-1235", "tel:18666621235")])
    private static let abroad = Line(id: "abroad", name: "Outside the US", detail: "Free helplines by country",
                                     actions: [("findahelpline.com", "https://findahelpline.com")])

    private var lines: [Line] {
        var helplines = kind == .eatingDisorder ? [Self.eating, Self.lifeline, Self.textLine] : [Self.lifeline, Self.textLine, Self.eating]
        if urgent { helplines.insert(Self.emergency, at: 0) }
        return helplines + [Self.abroad]
    }

    var body: some View {
        if compact {
            HStack(spacing: 10) {
                Image(systemName: "heart.text.square").foregroundStyle(Theme.rose).accessibilityHidden(true)
                Text("Help is one tap away:").foregroundStyle(Theme.dim)
                if urgent { Link("911", destination: URL(string: "tel:911")!) }
                Link("Call or text 988", destination: URL(string: "tel:988")!)
                if kind == .eatingDisorder { Link("866-662-1235", destination: URL(string: "tel:18666621235")!) }
            }
            .font(Theme.rounded(12, .medium)).tint(Theme.rose)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.black.opacity(0.55), in: Capsule())
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(urgent ? "Please reach out now" : "You don’t have to go through this alone")
                    .font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                Text("Free, confidential support, any time. \(app.store.settings.name) is an AI and can’t call anyone for you.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.dim)
                ForEach(lines) { line in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(line.name).font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.text)
                            if !line.detail.isEmpty { Text(line.detail).font(Theme.rounded(12)).foregroundStyle(Theme.faint) }
                        }
                        HStack(spacing: 8) {
                            ForEach(line.actions, id: \.label) { action in
                                Link(destination: URL(string: action.url)!) {
                                    Text(action.label).font(Theme.rounded(13, .medium)).foregroundStyle(Theme.text)
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .overlay(Capsule().stroke(Theme.rose.opacity(0.6)))
                                }
                                .buttonStyle(.tap)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 560, alignment: .leading)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .leading) {
                if urgent { RoundedRectangle(cornerRadius: 2).fill(Theme.rose).frame(width: 3).padding(.vertical, 12) }
            }
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.08)))
        }
    }
}

/// The quiet note under a reply that touched something hard (concern / elevated), as in
/// Chronicles' chat (SupportNotice in CrisisCard.tsx): the hand-and-heart icon, "support is
/// available", and a Find resources link that opens and closes the one-tap helplines.
/// Urgent signs get the full ResourcesCard instead.
struct SupportNotice: View {
    var kind: RiskKind?
    @State private var open = false

    private struct Chip: Identifiable { let id: String; let label: String; let url: String }

    /// The same lines, in the same order, as Chronicles (911 last: this isn't the urgent card).
    private var chips: [Chip] {
        let lifeline = [Chip(id: "call988", label: "Call 988", url: "tel:988"),
                        Chip(id: "text988", label: "Text 988", url: "sms:988"),
                        Chip(id: "chat988", label: "Chat with 988", url: "https://988lifeline.org/chat/")]
        let textLine = [Chip(id: "ctl", label: "Text HOME to 741741", url: "sms:741741&body=HOME")]
        let eating = [Chip(id: "ed", label: "Eating disorder helpline", url: "tel:18666621235")]
        let abroad = [Chip(id: "intl", label: "Outside the US", url: "https://findahelpline.com")]
        let emergency = [Chip(id: "911", label: "Call 911", url: "tel:911")]
        let middle = kind == .eatingDisorder ? lifeline + eating + textLine : lifeline + textLine + eating
        return middle + abroad + emergency
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image("SupportHand")
                .resizable().scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(Theme.dim)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("If you or someone you know is having a difficult time, support is available.")
                    .font(Theme.rounded(13)).foregroundStyle(Theme.text.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text("Find resources").font(Theme.rounded(13, .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .foregroundStyle(Theme.rose)
                }
                .buttonStyle(.tap)
                .accessibilityValue(open ? "Open" : "Closed")
                if open {
                    FlowLayout(spacing: 6) {
                        ForEach(chips) { chip in
                            Link(destination: URL(string: chip.url)!) {
                                Text(chip.label).font(Theme.rounded(13, .medium)).foregroundStyle(Theme.text)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .overlay(Capsule().stroke(Theme.rose.opacity(0.6)))
                            }
                            .buttonStyle(.tap)
                        }
                    }
                    .padding(.top, 6)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 560, alignment: .leading)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.08)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Crisis resources")
    }
}
