import Foundation
#if os(iOS)
import HealthKit
#endif

/// Apple Health for the bridge (`health.status`, `health.authorize`, `health.readDays`, and the
/// `health.changed` event). Read only: Smith never writes to Apple Health. Chronicles writes
/// each day as an entry in its "Apple Health" topic. HealthKit runs on iPhone and iPad; on the
/// Mac every answer is `available: false`.
@MainActor
final class HealthReader {
    struct Access: Equatable {
        let available: Bool
        /// The permission request has been made. HealthKit never tells an app whether read
        /// access was granted, so this is as much as can be known.
        let authorized: Bool
        var bridgeValue: [String: Any] { ["available": available, "authorized": authorized] }
    }

    struct Unavailable: LocalizedError {
        var errorDescription: String? { "Apple Health isn't available on this device." }
    }

    /// Apple Health has new data (from the observer queries); `health.changed` is sent.
    var onChange: (() -> Void)?

    let isAvailable: Bool

    #if os(iOS)
    private let store = HKHealthStore()
    private var observerQueries: [HKObserverQuery] = []
    private var changeNotice: Task<Void, Never>?
    /// The medications sheet (one medication at a time) is shown once, after the first request.
    private static let medicationsAskedKey = "health.medicationsAsked"
    #endif

    init() {
        #if os(iOS)
        isAvailable = HKHealthStore.isHealthDataAvailable()
        #else
        isAvailable = false
        #endif
    }

    // MARK: Access

    func status() async -> Access {
        #if os(iOS)
        guard isAvailable else { return Access(available: false, authorized: false) }
        let requested = await requestWasMade()
        if requested { startObserving() }
        return Access(available: true, authorized: requested)
        #else
        return Access(available: false, authorized: false)
        #endif
    }

    /// Shows Apple's permission sheet (Chronicles calls this from its Settings button only).
    /// The first time, the sheet for choosing medications follows, so doses can be read.
    func authorize() async throws -> Access {
        #if os(iOS)
        guard isAvailable else { return Access(available: false, authorized: false) }
        try await store.requestAuthorization(toShare: [], read: HealthTypes.readTypes)
        if !UserDefaults.standard.bool(forKey: Self.medicationsAskedKey) {
            UserDefaults.standard.set(true, forKey: Self.medicationsAskedKey)
            try? await store.requestPerObjectReadAuthorization(for: HKObjectType.userAnnotatedMedicationType(), predicate: nil)
        }
        let requested = await requestWasMade()
        if requested { startObserving() }
        return Access(available: true, authorized: requested)
        #else
        return Access(available: false, authorized: false)
        #endif
    }

    // MARK: Reading days

    /// Each local day from `from` to `to` (both included) that Apple Health has anything for.
    /// Before the permission request has been made there is nothing to read: an empty list.
    func readDays(from: String, to: String) async throws -> [HealthDay] {
        let days = try HealthDayRules.days(from: from, to: to)
        #if os(iOS)
        guard isAvailable else { throw Unavailable() }
        guard await requestWasMade() else { return [] }
        return await HealthKitDayReader(store: store, calendar: .current).read(days: days)
        #else
        _ = days
        throw Unavailable()
        #endif
    }

    #if os(iOS)
    private func requestWasMade() async -> Bool {
        let requestStatus = try? await store.statusForAuthorizationRequest(toShare: [], read: HealthTypes.readTypes)
        return requestStatus == .unnecessary
    }

    // MARK: Changes

    /// Observer queries on the figures Chronicles writes. Each report is passed on as one
    /// `health.changed`, a couple of seconds after the last (HealthKit reports in bursts).
    private func startObserving() {
        guard observerQueries.isEmpty else { return }
        let observedTypes: [HKSampleType] = [
            HKQuantityType(.stepCount), HKQuantityType(.dietaryWater), HKQuantityType(.activeEnergyBurned),
            HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(), HKObjectType.medicationDoseEventType(),
        ]
        for sampleType in observedTypes {
            let query = Self.observerQuery(for: sampleType) { [weak self] in
                Task { @MainActor in self?.noteChange() }
            }
            store.execute(query)
            observerQueries.append(query)
        }
    }

    /// The observer query, made off the main actor: HealthKit calls its handler on a background
    /// queue, and a handler made inside a main-actor method is checked to be on the main thread,
    /// which stops the app (as the speech permission callback did, 19 Dec 2026).
    private nonisolated static func observerQuery(for sampleType: HKSampleType, changed: @escaping @Sendable () -> Void) -> HKObserverQuery {
        HKObserverQuery(sampleType: sampleType, predicate: nil) { @Sendable _, completionHandler, error in
            completionHandler()
            if error == nil { changed() }
        }
    }

    private func noteChange() {
        changeNotice?.cancel()
        changeNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.onChange?()
        }
    }
    #endif
}

#if os(iOS)
/// The HealthKit queries behind `health.readDays`, ported from the old app's AppleHealth
/// reader. Off the main actor: a long range is many samples.
nonisolated struct HealthKitDayReader: Sendable {
    let store: HKHealthStore
    let calendar: Calendar

    func read(days: [String]) async -> [HealthDay] {
        guard let firstDay = days.first, let lastDay = days.last,
              let rangeStart = HealthDayRules.startOfDay(firstDay, calendar: calendar),
              let lastStart = HealthDayRules.startOfDay(lastDay, calendar: calendar),
              let rangeEnd = calendar.date(byAdding: .day, value: 1, to: lastStart) else { return [] }
        async let steps = dailySums(.stepCount, unit: .count(), from: rangeStart, to: rangeEnd)
        async let water = dailySums(.dietaryWater, unit: .literUnit(with: .milli), from: rangeStart, to: rangeEnd)
        async let energy = dailySums(.activeEnergyBurned, unit: .kilocalorie(), from: rangeStart, to: rangeEnd)
        async let sleep = sleepByNight(from: rangeStart, to: rangeEnd)
        async let workouts = workoutsByDay(from: rangeStart, to: rangeEnd)
        async let doses = dosesByDay(from: rangeStart, to: rangeEnd)
        async let quantityMetrics = quantityFigures(from: rangeStart, to: rangeEnd)
        async let categoryMetrics = categoryFigures(from: rangeStart, to: rangeEnd)

        var metrics = await quantityMetrics
        for (day, figures) in await categoryMetrics { metrics[day, default: [:]].merge(figures) { _, newer in newer } }
        let (nights, sleepStages) = await sleep
        for (day, figures) in sleepStages { metrics[day, default: [:]].merge(figures) { _, newer in newer } }
        // Their details belong to today (wheelchair use only: never age, sex, blood type or skin type)
        let today = HealthDayRules.dayKey(Date(), calendar: calendar)
        if days.contains(today), let wheelchair = try? store.wheelchairUse().wheelchairUse, wheelchair != .notSet {
            metrics[today, default: [:]]["Uses a wheelchair"] = wheelchair == .yes ? "yes" : "no"
        }
        return HealthDayRules.assemble(days: days, steps: await steps, waterMilliliters: await water,
                                       activeEnergyKilocalories: await energy, nights: nights,
                                       workouts: await workouts, doses: await doses, metrics: metrics)
    }

    /// A quantity summed per local day: day → total.
    private func dailySums(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> [String: Double] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(identifier), predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        guard let collection = try? await query.result(for: store) else { return [:] }
        var sums: [String: Double] = [:]
        collection.enumerateStatistics(from: start, to: end) { statistics, _ in
            if let sum = statistics.sumQuantity()?.doubleValue(for: unit) {
                sums[HealthDayRules.dayKey(statistics.startDate, calendar: calendar)] = sum
            }
        }
        return sums
    }

    static let sleepStageNames: [Int: String] = [
        HKCategoryValueSleepAnalysis.inBed.rawValue: "in bed",
        HKCategoryValueSleepAnalysis.awake.rawValue: "awake",
        HKCategoryValueSleepAnalysis.asleepCore.rawValue: "core",
        HKCategoryValueSleepAnalysis.asleepDeep.rawValue: "deep",
        HKCategoryValueSleepAnalysis.asleepREM.rawValue: "REM",
        HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue: "asleep",
    ]

    /// Each night (the day it ended on) and its hours by stage ("Sleep, deep": "1.4 h").
    private func sleepByNight(from start: Date, to end: Date) async -> ([String: HealthDayRules.Night], [String: [String: String]]) {
        // From noon the day before the first day: that night counts for the first morning
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis),
                                         predicate: HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-12 * 3600), end: end))],
            sortDescriptors: [])
        guard let samples = try? await query.result(for: store), !samples.isEmpty else { return ([:], [:]) }
        let asleepValues = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let asleepStretches = samples.filter { asleepValues.contains($0.value) }
            .map { HealthDayRules.Stretch(start: $0.startDate, end: $0.endDate) }
        let nights = HealthDayRules.nights(asleepStretches, calendar: calendar)
        var stages: [String: [String: String]] = [:]
        let byNight = Dictionary(grouping: samples) { HealthDayRules.sleepDay(endingAt: $0.endDate, calendar: calendar) }
        for (day, nightSamples) in byNight {
            for (stageValue, stageSamples) in Dictionary(grouping: nightSamples, by: \.value) {
                let joined = HealthDayRules.merged(stageSamples.map { HealthDayRules.Stretch(start: $0.startDate, end: $0.endDate) })
                let hours = joined.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) } / 3600
                stages[day, default: [:]]["Sleep, \(Self.sleepStageNames[stageValue] ?? "other")"] = HealthDayRules.number(hours) + " h"
            }
        }
        return (nights, stages)
    }

    /// Every other quantity type, per day: a total for those that add up (distance, flights…),
    /// the average with the lowest and highest for readings (heart rate, blood pressure…), in
    /// the units their Health app uses.
    private func quantityFigures(from start: Date, to end: Date) async -> [String: [String: String]] {
        let ownFields: Set<HKQuantityTypeIdentifier> = [.stepCount, .dietaryWater, .activeEnergyBurned]
        let types = HealthTypes.quantityTypes.filter { !ownFields.contains(HKQuantityTypeIdentifier(rawValue: $0.identifier)) }
        let preferredUnits = (try? await store.preferredUnits(for: Set(types))) ?? [:]
        let store = self.store
        let calendar = self.calendar
        return await withTaskGroup(of: [String: [String: String]].self) { group in
            for quantityType in types {
                guard let unit = preferredUnits[quantityType] else { continue }
                group.addTask {
                    let adds = quantityType.aggregationStyle == .cumulative
                    let options: HKStatisticsOptions = adds ? .cumulativeSum : [.discreteAverage, .discreteMin, .discreteMax]
                    let query = HKStatisticsCollectionQueryDescriptor(
                        predicate: .quantitySample(type: quantityType, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
                        options: options, anchorDate: start, intervalComponents: DateComponents(day: 1))
                    guard let collection = try? await query.result(for: store) else { return [:] }
                    let label = HealthDayRules.label(quantityType.identifier)
                    func text(_ quantity: HKQuantity?) -> String? {
                        guard let value = quantity?.doubleValue(for: unit) else { return nil }
                        return HealthDayRules.figureText(value, unit: unit.unitString)
                    }
                    var byDay: [String: [String: String]] = [:]
                    collection.enumerateStatistics(from: start, to: end) { statistics, _ in
                        let day = HealthDayRules.dayKey(statistics.startDate, calendar: calendar)
                        if adds {
                            if let total = text(statistics.sumQuantity()) { byDay[day, default: [:]][label] = total }
                        } else if let average = text(statistics.averageQuantity()) {
                            let lowest = text(statistics.minimumQuantity())
                            let highest = text(statistics.maximumQuantity())
                            if let lowest, let highest, lowest != highest {
                                byDay[day, default: [:]][label] = "\(average) on average (lowest \(lowest), highest \(highest))"
                            } else {
                                byDay[day, default: [:]][label] = average
                            }
                        }
                    }
                    return byDay
                }
            }
            var all: [String: [String: String]] = [:]
            for await partial in group {
                for (day, figures) in partial { all[day, default: [:]].merge(figures) { _, newer in newer } }
            }
            return all
        }
    }

    static let severityNames: [Int: String] = [
        HKCategoryValueSeverity.notPresent.rawValue: "not present",
        HKCategoryValueSeverity.mild.rawValue: "mild",
        HKCategoryValueSeverity.moderate.rawValue: "moderate",
        HKCategoryValueSeverity.severe.rawValue: "severe",
    ]

    /// Every category type but sleep (its stages come with the nights), per day: how often it
    /// was logged, for how long, and (symptoms) how bad at worst.
    private func categoryFigures(from start: Date, to end: Date) async -> [String: [String: String]] {
        let store = self.store
        let calendar = self.calendar
        let types = HealthTypes.categoryTypes.filter { $0.identifier != HKCategoryTypeIdentifier.sleepAnalysis.rawValue }
        return await withTaskGroup(of: [String: [String: String]].self) { group in
            for categoryType in types {
                group.addTask {
                    let query = HKSampleQueryDescriptor(
                        predicates: [.categorySample(type: categoryType, predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
                        sortDescriptors: [])
                    guard let samples = try? await query.result(for: store), !samples.isEmpty else { return [:] }
                    let label = HealthDayRules.label(categoryType.identifier)
                    var byDay: [String: [String: String]] = [:]
                    for (day, daySamples) in Dictionary(grouping: samples, by: { HealthDayRules.dayKey($0.startDate, calendar: calendar) }) {
                        let minutes = daySamples.reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) } / 60
                        let worst = daySamples.map(\.value).max() ?? 0
                        let severity = label == "Mindful session" ? nil : Self.severityNames[worst]
                        byDay[day, default: [:]][label] = HealthDayRules.categoryPhrase(
                            timesLogged: daySamples.count, totalMinutes: minutes, worstSeverity: severity)
                    }
                    return byDay
                }
            }
            var all: [String: [String: String]] = [:]
            for await partial in group {
                for (day, figures) in partial { all[day, default: [:]].merge(figures) { _, newer in newer } }
            }
            return all
        }
    }

    /// Workouts by the day they started.
    private func workoutsByDay(from start: Date, to end: Date) async -> [String: [HealthDay.Workout]] {
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let workouts = try? await query.result(for: store) else { return [:] }
        var byDay: [String: [HealthDay.Workout]] = [:]
        for workout in workouts {
            let activity = Self.activity(workout.workoutActivityType)
            let kilocalories = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            byDay[HealthDayRules.dayKey(workout.startDate, calendar: calendar), default: []].append(
                HealthDay.Workout(kind: activity.kind, name: activity.name, minutes: workout.duration / 60,
                                  kilocalories: kilocalories, start: HealthDayRules.clockText(workout.startDate, calendar: calendar)))
        }
        return byDay
    }

    /// Doses logged in Apple Health (taken or skipped), by the day they were due (or logged),
    /// for the medications the person let Smith read.
    private func dosesByDay(from start: Date, to end: Date) async -> [String: [HealthDay.Dose]] {
        guard let medications = try? await HKUserAnnotatedMedicationQueryDescriptor().result(for: store), !medications.isEmpty else { return [:] }
        var names: [String: String] = [:]
        for medication in medications {
            names[medication.medication.identifier.description] = medication.nickname ?? medication.medication.displayText
        }
        let query = HKSampleQueryDescriptor(
            predicates: [.sample(type: HKObjectType.medicationDoseEventType(), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await query.result(for: store) else { return [:] }
        var byDay: [String: [HealthDay.Dose]] = [:]
        for sample in samples {
            guard let doseEvent = sample as? HKMedicationDoseEvent,
                  doseEvent.logStatus == .taken || doseEvent.logStatus == .skipped,
                  let name = names[doseEvent.medicationConceptIdentifier.description] else { continue }
            let day = HealthDayRules.dayKey(doseEvent.scheduledDate ?? doseEvent.startDate, calendar: calendar)
            let amount = doseEvent.doseQuantity.map { HealthDayRules.figureText($0, unit: doseEvent.unit.unitString) }
            byDay[day, default: []].append(HealthDay.Dose(
                name: name,
                status: doseEvent.logStatus == .taken ? "taken" : "skipped",
                time: HealthDayRules.clockText(doseEvent.startDate, calendar: calendar),
                scheduledTime: doseEvent.scheduledDate.map { HealthDayRules.clockText($0, calendar: calendar) },
                dose: amount))
        }
        return byDay
    }

    /// Chronicles' exercise type for an Apple workout, and Apple's name for it.
    static func activity(_ activityType: HKWorkoutActivityType) -> (kind: String, name: String) {
        switch activityType {
        case .walking: ("walking", "Walking")
        case .hiking: ("walking", "Hiking")
        case .running: ("running", "Running")
        case .cycling: ("cycling", "Cycling")
        case .swimming: ("swimming", "Swimming")
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: ("strength", "Strength training")
        case .yoga: ("yoga", "Yoga")
        case .mindAndBody: ("breathing", "Mind and body")
        case .highIntensityIntervalTraining: ("cardio", "HIIT")
        case .mixedCardio: ("cardio", "Cardio")
        case .elliptical: ("cardio", "Elliptical")
        case .stairClimbing, .stairs: ("cardio", "Stairs")
        case .rowing: ("cardio", "Rowing")
        case .dance, .socialDance, .cardioDance: ("cardio", "Dance")
        case .pilates: ("other", "Pilates")
        case .flexibility: ("other", "Stretching")
        case .cooldown: ("other", "Cooldown")
        case .tennis: ("other", "Tennis")
        case .golf: ("other", "Golf")
        default: ("other", "Workout")
        }
    }
}
#endif
