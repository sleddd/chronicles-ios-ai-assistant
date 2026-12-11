import Foundation

/// Health's printouts, as Chronicles prints them (HealthView's print report): a title, the day
/// it was printed, and a table. Plain HTML with its own quiet styles, for the system's printing.
public enum HealthPrint {
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static let style = """
        body { font-family: -apple-system, Helvetica, Arial, sans-serif; color: #1d2430; margin: 32px; font-size: 12px; }
        h1 { font-weight: 300; font-size: 26px; margin: 0 0 4px; }
        h2 { font-weight: 400; font-size: 16px; margin: 24px 0 8px; }
        .printed { color: #6b7684; margin: 0 0 18px; }
        table { width: 100%; border-collapse: collapse; }
        th { text-align: left; font-weight: 600; color: #4f5f72; border-bottom: 1px solid #c9d3de; padding: 6px 8px; }
        td { border-bottom: 1px solid #e3e8ee; padding: 6px 8px; vertical-align: top; }
        .note { color: #6b7684; margin-top: 18px; }
        """

    /// A page: its title, the day it was printed, and its sections (each an optional heading and a table or lines).
    public static func page(title: String, printedOn: Date, subtitle: String? = nil, sections: [Section]) -> String {
        let printed = printedOn.formatted(.dateTime.month(.wide).day().year())
        var body = "<h1>\(escape(title))</h1><p class=\"printed\">Printed \(escape(printed))\(subtitle.map { " · " + escape($0) } ?? "")</p>"
        for section in sections {
            if let heading = section.heading { body += "<h2>\(escape(heading))</h2>" }
            if !section.columns.isEmpty {
                body += "<table><tr>" + section.columns.map { "<th>\(escape($0))</th>" }.joined() + "</tr>"
                if section.rows.isEmpty { body += "<tr><td colspan=\"\(section.columns.count)\">No entries.</td></tr>" }
                for row in section.rows { body += "<tr>" + row.map { "<td>\(escape($0))</td>" }.joined() + "</tr>" }
                body += "</table>"
            }
            for line in section.lines { body += "<p>\(escape(line))</p>" }
            if let note = section.note { body += "<p class=\"note\">\(escape(note))</p>" }
        }
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(escape(title))</title><style>\(style)</style></head><body>\(body)</body></html>"
    }

    public struct Section: Sendable {
        public var heading: String?
        public var columns: [String]
        public var rows: [[String]]
        public var lines: [String]
        public var note: String?
        public init(heading: String? = nil, columns: [String] = [], rows: [[String]] = [], lines: [String] = [], note: String? = nil) {
            self.heading = heading; self.columns = columns; self.rows = rows; self.lines = lines; self.note = note
        }
    }

    static func shortDate(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().year()) }

    /// Medications: Entry | Dosage | How often | Active | Notes | Date (newest first).
    public static func medications(_ all: [LiveEntry], topics: [Int: String], printedOn: Date = Date()) -> String {
        let rows = HealthLibrary.entries(all, topics: topics, kind: .medication)
            .sorted { $0.createdAt > $1.createdAt }
            .map { entry -> [String] in
                let fields = HealthLibrary.fields(entry)
                let name = HealthLibrary.string(fields["medicationName"]).isEmpty ? HealthLibrary.firstLine(entry) : HealthLibrary.string(fields["medicationName"])
                let frequency = HealthLibrary.string(fields["frequency"])
                return [name, HealthLibrary.string(fields["dosage"]), HealthLibrary.frequencyWords[frequency] ?? frequency,
                        fields["isActive"]?.bool == false ? "No" : "Yes", HealthLibrary.string(fields["notes"]),
                        ExportParser.parseISO(entry.createdAt).map(shortDate) ?? ""]
            }
        return page(title: "Medications", printedOn: printedOn,
                    sections: [Section(columns: ["Entry", "Dosage", "How often", "Active", "Notes", "Date"], rows: rows)])
    }

    /// Allergies: Entry | Severity | Allergen | Reaction | Notes | Date.
    public static func allergies(_ all: [LiveEntry], topics: [Int: String], printedOn: Date = Date()) -> String {
        let rows = HealthLibrary.entries(all, topics: topics, kind: .allergy)
            .sorted { $0.createdAt > $1.createdAt }
            .map { entry -> [String] in
                let fields = HealthLibrary.fields(entry)
                return [HealthLibrary.firstLine(entry), HealthLibrary.number(fields["severity"]).map { "\(Int($0))/10" } ?? "",
                        HealthLibrary.string(fields["allergen"]), HealthLibrary.string(fields["reaction"]), HealthLibrary.string(fields["notes"]),
                        ExportParser.parseISO(entry.createdAt).map(shortDate) ?? ""]
            }
        return page(title: "Allergies", printedOn: printedOn,
                    sections: [Section(columns: ["Entry", "Severity", "Allergen", "Reaction", "Notes", "Date"], rows: rows)])
    }

    /// Symptoms over a period: the summary table, then each time they happened.
    public static func symptoms(_ rows: [HealthLibrary.SymptomRow], rangeLabel: String, printedOn: Date = Date()) -> String {
        let table = rows.map { row in
            [row.name, row.detail, "\(row.times)", "\(row.days)", row.average.map { String(format: "%.1f", $0) } ?? "—",
             row.worst.map { "\($0) · \(KindForms.severityWord($0))" } ?? "—", row.last]
        }
        var times: [[String]] = []
        for row in rows {
            for event in row.events {
                let severity: String = event.severity.map { "\($0) \(KindForms.severityWord($0))" } ?? ""
                let lasted: String = event.minutes.map { "\($0) min" } ?? ""
                times.append([event.day, event.time, row.name, severity, lasted])
            }
        }
        times.sort { first, second in first[0] != second[0] ? first[0] > second[0] : first[1] > second[1] }
        return page(title: "Symptoms", printedOn: printedOn, subtitle: rangeLabel, sections: [
            Section(columns: ["Symptom", "", "Times", "Days", "Average", "Worst", "Last"], rows: table),
            Section(heading: "Each time", columns: ["Day", "Time", "Symptom", "Severity", "Lasted"], rows: times),
        ])
    }

    /// The report: logged days, the usual mood, sleep, exercise, stress and social time, exercise, and each symptom.
    public static func report(_ report: HealthLibrary.Report, exercise: (sessions: Int, minutes: Int, perWeek: Double), rangeLabel: String,
                              printedOn: Date = Date()) -> String {
        page(title: "Health report", printedOn: printedOn, subtitle: rangeLabel, sections: [
            Section(lines: ["Logged \(report.loggedDays) of \(report.periodDays) days. Days with nothing logged aren't counted as symptom-free."]),
            Section(heading: "How it's been", columns: ["", "Usual"], rows: [
                ["Mood", report.moodWord ?? "—"], ["Sleep", report.sleepAverage.map { String(format: "%.1f h a night", $0) } ?? "—"],
                ["Social time", report.socialWord ?? "—"], ["Exercise", report.exerciseMinutesPerDay.map { "\(Int($0)) min a day" } ?? "—"],
                ["Stress", report.stressWord ?? "—"],
            ]),
            Section(heading: "Exercise", lines: ["\(exercise.sessions) sessions · \(exercise.minutes) minutes · \(HealthLibrary.format(exercise.perWeek, key: "x")) times a week"]),
            Section(heading: "Symptoms", columns: ["Symptom", "Days", "Usually"], rows: report.symptoms.map { [$0.name, "\($0.days)", $0.usual] },
                    note: "This report isn't medical advice, and it can get things wrong. These are averages over the days you logged, not causes. Talk to a doctor or other health professional about any health concerns."),
        ])
    }
}
