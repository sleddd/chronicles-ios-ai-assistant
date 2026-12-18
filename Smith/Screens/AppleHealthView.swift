import SwiftUI
import Charts
import SmithCore

/// Health → Apple Health: connecting it (on the iPad), today's figures, the week's steps and
/// sleep, recent workouts and vitals. On the Mac, which can't read Apple Health, the figures the
/// iPad brought into Chronicles.
struct AppleHealthView: View {
    @Environment(AppModel.self) private var app
    let entries: [LiveEntry]
    let topics: [Int: String]

    private var health: AppleHealth { app.appleHealth }
    /// Weight in pounds where the region measures that way.
    private static var inPounds: Bool { Locale.current.measurementSystem != .metric }

    var body: some View {
        VStack(alignment: .leading, spacing: HealthScreen.partSpacing) {
            HStack(spacing: 12) {
                Text(verbatim: "Apple Health").font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText)
                Spacer()
                if health.isAvailable && health.isOn {
                    if health.isSyncing { ProgressView().controlSize(.small) }
                    else { OutlinePillButton(title: "Sync now") { Task { await app.syncAppleHealth() } } }
                }
            }
            .padding(.top, 14)
            if !health.isAvailable {
                fromChronicles
            } else if !health.isOn {
                connect
            } else {
                status
                today
                weekCharts
                workouts
            }
        }
        .task(id: health.isOn) { await health.loadStats() }
    }

    // MARK: connecting

    private var connect: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Bring Apple Health into Chronicles")
                .font(Theme.openSans(18, weightValue: 600)).foregroundStyle(Theme.planText)
            Text(verbatim: "Smith reads your sleep, water, steps, workouts and medication doses from Apple Health and adds them to Chronicles, so they count in your reports on every device. Apple Health's figures fill each day's check-in; a figure you change yourself stays yours. Doses you log in Apple Health tick the matching medication. Nothing is written to Apple Health.")
                .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            OutlinePillButton(title: "Connect Apple Health") {
                Task {
                    await health.turnOn()
                    guard health.isOn else { return }
                    await health.chooseMedications()
                    await app.syncAppleHealth()
                }
            }
            if let problem = health.problem {
                Text(verbatim: problem).font(Theme.openSans(14)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .chroniclesCard(padding: 24)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(health.problem == nil ? NameTagStyle.voiceOn : Theme.amber).frame(width: 7, height: 7)
                Text(verbatim: health.lastSynced.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet")
                    .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                Spacer()
                Button("Choose medications") { Task { await health.chooseMedications(); await app.syncAppleHealth() } }.buttonStyle(.tap)
                    .font(Theme.openSans(13, weightValue: 500)).foregroundStyle(Theme.planAccent)
                Button("Disconnect") { health.turnOff() }.buttonStyle(.tap)
                    .font(Theme.openSans(13, weightValue: 500)).foregroundStyle(Theme.planSecondary)
            }
            if let problem = health.problem {
                Text(verbatim: problem).font(Theme.openSans(14)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
            if !health.unmatchedMedications.isEmpty {
                Text(verbatim: "Not ticked: \(health.unmatchedMedications.joined(separator: ", ")) isn't in your Chronicles med list under that name.")
                    .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: today

    private var today: some View {
        let day = health.week.last
        let vitals = health.vitals
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14, alignment: .top)], spacing: 14) {
            tile("Steps", value: day.map { HealthCompare.countText($0.steps) } ?? "—", caption: "today")
            tile("Sleep", value: day.flatMap { $0.sleepHours > 0 ? String(format: "%.1f", $0.sleepHours) : nil } ?? "—", unit: "h", caption: "last night")
            tile("Water", value: day.map { "\(Int(($0.waterMilliliters / AppleHealthSync.glassMilliliters).rounded()))" } ?? "—", unit: "glasses", caption: "today")
            tile("Exercise", value: day.map { "\(Int($0.exerciseMinutes.rounded()))" } ?? "—", unit: "min", caption: "today")
            tile("Active energy", value: day.map { "\(Int($0.activeCalories.rounded()))" } ?? "—", unit: "kcal", caption: "today")
            tile("Resting heart rate", value: vitals.restingHeartRate.map { "\(Int($0.rounded()))" } ?? "—", unit: "bpm", caption: "latest")
            tile("Heart rate variability", value: vitals.heartRateVariability.map { "\(Int($0.rounded()))" } ?? "—", unit: "ms", caption: "latest")
            tile("Weight", value: vitals.weightKilograms.map { weight in Self.inPounds ? "\(Int((weight * 2.20462).rounded()))" : String(format: "%.1f", weight) } ?? "—",
                 unit: Self.inPounds ? "lb" : "kg", caption: "latest")
        }
    }

    private func tile(_ title: String, value: String, unit: String = "", caption: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(Theme.openSans(14, weightValue: 600)).foregroundStyle(Theme.planSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: value).font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText)
                if !unit.isEmpty && value != "—" { Text(verbatim: unit).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary) }
            }
            Text(verbatim: caption).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .chroniclesCard(padding: 18)
    }

    // MARK: the week

    @ViewBuilder private var weekCharts: some View {
        if !health.week.isEmpty {
            HStack(alignment: .top, spacing: 14) {
                chart("Steps", health.week.map { ($0.day, $0.steps) }, color: NameTagStyle.voiceOn)
                chart("Sleep (h)", health.week.map { ($0.day, $0.sleepHours) }, color: Theme.violet)
            }
        }
    }

    private func chart(_ title: String, _ points: [(day: String, value: Double)], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title).font(Theme.openSans(15, weightValue: 600)).foregroundStyle(Theme.planText)
            Chart(points, id: \.day) { point in
                BarMark(x: .value("Day", HealthScreen.date(point.day), unit: .day), y: .value(title, point.value))
                    .foregroundStyle(color.gradient).cornerRadius(4)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
            .frame(height: 140)
        }
        .frame(maxWidth: .infinity)
        .chroniclesCard(padding: 18)
    }

    @ViewBuilder private var workouts: some View {
        let recent = health.vitals.workouts.reversed()
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                EntryLabel("Workouts this week").padding(.bottom, 10)
                ForEach(Array(recent), id: \.id) { workout in
                    Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                    HStack {
                        Text(verbatim: workout.activityName).font(Theme.openSans(16)).foregroundStyle(Theme.planText)
                        Spacer()
                        Text(verbatim: [
                            "\(Int(workout.minutes.rounded())) min",
                            workout.miles.flatMap { $0 > 0.05 ? String(format: "%.1f mi", $0) : nil },
                            workout.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()),
                        ].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                    }
                    .padding(.vertical, 12)
                }
            }
            .chroniclesCard(padding: 24)
        }
    }

    // MARK: the Mac

    @ViewBuilder private var fromChronicles: some View {
        Text(verbatim: "Apple Health is read on your iPad. What it brings into Chronicles shows here and in Reports.")
            .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
        let checkIns = HealthCompare.wellness(entries).filter { $0.date > Day.addDays(Day.key(), -7) }.sorted { $0.date < $1.date }
        let synced = entries.filter { $0.metadata["_appleHealth"] != nil || $0.metadata["_appleHealthID"] != nil }
        if synced.isEmpty {
            Text(verbatim: "Nothing has come in from Apple Health yet. Connect it on your iPad in Health, Apple Health.")
                .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            // Today, as the iPad brought it in: steps, sleep, water and every other figure Apple Health has
            let cards = entries.filter { $0.metadata["_widgetType"]?.string == "wellness-checkin" }
                .compactMap { WellnessDay(entryID: String($0.id), fields: $0.metadata["_customFields"] ?? [:]) }
            let today = WellnessDay.oneADay(cards).first { $0.date == Day.key() }
            Text(verbatim: "Today").font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14, alignment: .top)], spacing: 14) {
                tile("Steps", value: (today?.steps ?? 0) > 0 ? HealthCompare.countText(today!.steps) : "—", caption: "today")
                tile("Sleep", value: (today?.sleepHours ?? 0) > 0 ? String(format: "%.1f", today!.sleepHours) : "—", unit: "h", caption: "last night")
                tile("Water", value: (today?.water ?? 0) > 0 ? "\(today!.water)" : "—", unit: "glasses", caption: "today")
                ForEach((today?.appleHealth ?? [:]).keys.sorted(), id: \.self) { label in
                    tile(label, value: today?.appleHealth[label] ?? "—", caption: "today")
                }
            }
            Text(verbatim: "This week").font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText).padding(.top, 6)
            HStack(alignment: .top, spacing: 14) {
                chart("Steps", checkIns.map { ($0.date, $0.steps) }, color: NameTagStyle.voiceOn)
                chart("Sleep (h)", checkIns.map { ($0.date, $0.sleepHours) }, color: Theme.violet)
                chart("Water (glasses)", checkIns.map { ($0.date, $0.water) }, color: Theme.teal)
            }
        }
    }
}
