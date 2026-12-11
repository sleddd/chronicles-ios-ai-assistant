import Foundation

/// The real-world time lines of the turn note, ported from Oread prompt/describeTime.js: what
/// time it is for the person, and how long since their previous message. Background only; the
/// guidance forbids using a late hour to suggest they should sleep, eat or stop.
public enum TimeNote {
    static let secondsPerMinute = 60.0
    static let secondsPerHour = 60 * secondsPerMinute
    static let secondsPerDay = 24 * secondsPerHour
    /// Gaps shorter than this are just the conversation flowing, so they go unmentioned.
    static let noticeableGap = 30 * secondsPerMinute
    /// Oread's en-US long date with time, e.g. "Saturday, October 31, 2026 at 9:40 PM".
    static let dateFormat = "EEEE, MMMM d, yyyy 'at' h:mm a"

    /// `previousMessageAt` is nil for the first message.
    public static func text(
        now: Date,
        timeZone: TimeZone,
        previousMessageAt: Date?,
        companionName: String,
        personName: String?
    ) -> String {
        let person = EngineTexts.personName(personName)
        var lines = [EngineTexts.timeLine.replacingOccurrences(of: "{time}", with: formatted(now, timeZone))]
        let gap = now.timeIntervalSince(previousMessageAt ?? now)
        if gap >= noticeableGap {
            lines.append(EngineTexts.gapLine.replacingOccurrences(of: "{gap}", with: describeGap(gap)))
        }
        lines.append(EngineTexts.timeGuidance)
        return lines
            .map { line in EngineTexts.filled(line, companion: companionName, person: person) }
            .joined(separator: "\n")
    }

    static func formatted(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = dateFormat
        return formatter.string(from: date)
    }

    static func describeGap(_ gap: TimeInterval) -> String {
        if gap >= secondsPerDay {
            return countOf(Int(gap / secondsPerDay), "day")
        }
        if gap >= secondsPerHour {
            return countOf(Int(gap / secondsPerHour), "hour")
        }
        return countOf(Int(gap / secondsPerMinute), "minute")
    }

    static func countOf(_ amount: Int, _ unit: String) -> String {
        amount == 1 ? "1 \(unit)" : "\(amount) \(unit)s"
    }
}
