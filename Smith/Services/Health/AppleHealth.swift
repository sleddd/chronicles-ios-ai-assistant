import Foundation
import SmithCore
#if os(iOS)
import HealthKit
#endif

/// Apple Health, read on the iPad (HealthKit doesn't run on the Mac, which sees what was brought
/// into Chronicles). Only read, never written: sleep, water, steps, workouts and medication doses
/// go into Chronicles (`AppleHealthSync` has the rules), and today's figures show in Health.
@MainActor @Observable
final class AppleHealth {
    /// One day's figures for the Apple Health view.
    struct DayStats: Identifiable, Equatable {
        var id: String { day }
        let day: String
        var steps: Double = 0
        var sleepHours: Double = 0
        var waterMilliliters: Double = 0
        var activeCalories: Double = 0
        var exerciseMinutes: Double = 0
    }

    struct Vitals: Equatable {
        var restingHeartRate: Double?
        var heartRateVariability: Double?
        var weightKilograms: Double?
        var workouts: [AppleHealthSync.Workout] = []
    }

    /// HealthKit runs here (an iPad, not the Mac).
    let isAvailable: Bool
    /// They turned the sync on (kept on this device).
    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: Self.onKey) } }
    var isSyncing = false
    var lastSynced: Date? { didSet { UserDefaults.standard.set(lastSynced, forKey: Self.lastSyncedKey) } }
    /// Why the last sync or read didn't work, in their words.
    var problem: String?
    /// The last 7 days, oldest first, and the latest vitals.
    var week: [DayStats] = []
    /// Medications in Apple Health that match none in Chronicles (their doses aren't ticked).
    var unmatchedMedications: [String] = []
    var vitals = Vitals()

    private static let onKey = "appleHealth.on"
    private static let lastSyncedKey = "appleHealth.lastSynced"
    private static let ledgerKey = "appleHealth.applied"
    /// How far back each sync looks (it is safe to repeat: nothing is brought in twice).
    static let syncDays = 14
    /// Doses: a week (Chronicles lets the AI app add a limited number of dose records a day).
    static let doseDays = 7

    #if os(iOS)
    private let store = HKHealthStore()
    #endif

    init() {
        #if os(iOS)
        isAvailable = HKHealthStore.isHealthDataAvailable()
        #else
        isAvailable = false
        #endif
        isOn = UserDefaults.standard.bool(forKey: Self.onKey)
        lastSynced = UserDefaults.standard.object(forKey: Self.lastSyncedKey) as? Date
    }

    // MARK: what was brought in already

    /// Apple Health ids (workouts, doses) already brought in, so one is never added twice, nor
    /// again after they remove it in Chronicles.
    private var applied: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.ledgerKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(5000)), forKey: Self.ledgerKey) }
    }

    // MARK: access

    /// Asks for read access (Apple's sheet; medications are chosen one by one on a sheet of their own).
    func turnOn() async {
        #if os(iOS)
        guard isAvailable else { return }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            // On as soon as Apple's sheet is answered: the medications sheet is its own step, and
            // never holds the rest back
            isOn = true
            problem = nil
        } catch {
            problem = Self.explain(error)
        }
        #endif
    }

    func turnOff() { isOn = false }

    /// Apple's sheet for choosing which medications Smith may read (their doses tick Chronicles).
    func chooseMedications() async {
        #if os(iOS)
        guard isAvailable else { return }
        do {
            try await store.requestPerObjectReadAuthorization(for: HKObjectType.userAnnotatedMedicationType(), predicate: nil)
        } catch {
            problem = "The medications couldn't be chosen: \(error.localizedDescription)"
        }
        #endif
    }

    // MARK: sync

    /// Brings Apple Health into Chronicles: the last two weeks' sleep, water and steps into each day's
    /// check-in, new workouts as Exercise entries, and the last week's doses ticked.
    func sync(into chronicles: ChroniclesConnection, medications: [Medication]) async {
        #if os(iOS)
        guard isAvailable, isOn, !isSyncing, chronicles.isUnlocked else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let days = try await dayFigures(days: Self.syncDays)
            var problems: [String] = []
            if let problem = await chronicles.bringInCheckIns(days) { problems.append(problem) }
            let workouts = try await workouts(days: Self.syncDays).filter { !applied.contains($0.id) }
            let (addedWorkouts, workoutProblem) = await chronicles.bringInWorkouts(workouts)
            applied.formUnion(addedWorkouts)
            if let workoutProblem { problems.append(workoutProblem) }
            let doses = (try? await doses(days: Self.doseDays)) ?? []
            let (tickedDoses, doseProblem, unmatched) = await chronicles.bringInDoses(doses.filter { !applied.contains($0.id) }, medications: medications)
            applied.formUnion(tickedDoses)
            unmatchedMedications = unmatched.sorted()
            if let doseProblem { problems.append(doseProblem) }
            problem = problems.first
            lastSynced = Date()
            await loadStats()
        } catch {
            problem = Self.explain(error)
        }
        #endif
    }

    /// The last 7 days' figures and the latest vitals, for the Apple Health view.
    func loadStats() async {
        #if os(iOS)
        guard isAvailable, isOn else { return }
        do {
            let figures = try await dayFigures(days: 7)
            let energy = try await dailySums(.activeEnergyBurned, unit: .kilocalorie(), days: 7)
            let exercise = try await dailySums(.appleExerciseTime, unit: .minute(), days: 7)
            week = figures.map { figure in
                DayStats(day: figure.day, steps: figure.steps ?? 0, sleepHours: figure.sleepHours ?? 0,
                         waterMilliliters: figure.waterMilliliters ?? 0,
                         activeCalories: energy[figure.day] ?? 0, exerciseMinutes: exercise[figure.day] ?? 0)
            }
            vitals = Vitals(restingHeartRate: try await latest(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute())),
                            heartRateVariability: try await latest(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli)),
                            weightKilograms: try await latest(.bodyMass, unit: .gramUnit(with: .kilo)),
                            workouts: try await workouts(days: 7))
        } catch {
            problem = Self.explain(error)
        }
        #endif
    }

    #if os(iOS)
    // MARK: reading HealthKit

    private static var readTypes: Set<HKObjectType> {
        [HKQuantityType(.stepCount), HKQuantityType(.dietaryWater), HKQuantityType(.activeEnergyBurned),
         HKQuantityType(.appleExerciseTime), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN),
         HKQuantityType(.bodyMass), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling),
         HKQuantityType(.distanceSwimming), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
        // (Not medication doses: HealthKit refuses them here. Doses are readable for the medications
        // chosen on the per-medication sheet, `requestPerObjectReadAuthorization`.)
    }

    private static func explain(_ error: Error) -> String {
        if let healthError = error as? HKError {
            switch healthError.code {
            case .errorAuthorizationDenied, .errorAuthorizationNotDetermined:
                return "Smith doesn't have access to Apple Health. You can allow it in Settings, Health, Data Access."
            case .errorHealthDataUnavailable: return "Apple Health isn't available on this device."
            case .errorHealthDataRestricted: return "Apple Health is restricted on this device."
            default: break
            }
        }
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("entitlement") {
            return "This build of Smith isn't allowed to use Apple Health. Signing with a paid Apple Developer account turns it on."
        }
        return "Apple Health couldn't be read: \(text)"
    }

    private func startOfDay(daysAgo: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: Date()))!
    }

    /// A quantity summed per day over the last `days` days (today included): day → total.
    private func dailySums(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async throws -> [String: Double] {
        let start = startOfDay(daysAgo: days - 1)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: HKSamplePredicate.quantitySample(type: HKQuantityType(identifier), predicate: predicate),
            options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        let collection = try await query.result(for: store)
        var sums: [String: Double] = [:]
        collection.enumerateStatistics(from: start, to: Date()) { statistics, _ in
            if let sum = statistics.sumQuantity()?.doubleValue(for: unit) { sums[Day.key(for: statistics.startDate)] = sum }
        }
        return sums
    }

    /// Hours asleep per morning over the last `days` days.
    private func sleepByDay(days: Int) async throws -> [String: Double] {
        // From the evening before the first day
        let start = startOfDay(daysAgo: days).addingTimeInterval(12 * 3600)
        let query = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [])
        let asleepValues = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let stretches = try await query.result(for: store).filter { asleepValues.contains($0.value) }
        let byDay = Dictionary(grouping: stretches) { AppleHealthSync.sleepDay(endingAt: $0.endDate) }
        return byDay.mapValues { samples in AppleHealthSync.asleepHours(samples.map { ($0.startDate, $0.endDate) }) }
    }

    private func dayFigures(days: Int) async throws -> [AppleHealthSync.DayFigures] {
        let steps = try await dailySums(.stepCount, unit: .count(), days: days)
        let water = try await dailySums(.dietaryWater, unit: .literUnit(with: .milli), days: days)
        let sleep = try await sleepByDay(days: days)
        return (0..<days).reversed().map { daysAgo in
            let day = Day.key(for: startOfDay(daysAgo: daysAgo))
            return AppleHealthSync.DayFigures(day: day, sleepHours: sleep[day], waterMilliliters: water[day], steps: steps[day])
        }
    }

    private func latest(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Double? {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(identifier))],
                                            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        return try await query.result(for: store).first?.quantity.doubleValue(for: unit)
    }

    private func workouts(days: Int) async throws -> [AppleHealthSync.Workout] {
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: startOfDay(daysAgo: days - 1), end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { workout in
            let (type, name) = Self.activity(workout.workoutActivityType)
            let distances: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
            let miles = distances.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .mile()) }.max()
            let calories = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            return AppleHealthSync.Workout(id: workout.uuid.uuidString, start: workout.startDate, minutes: workout.duration / 60,
                                           exerciseType: type, activityName: name, miles: miles, calories: calories)
        }
    }

    /// The medication doses logged in Apple Health (taken or skipped) over the last `days` days.
    private func doses(days: Int) async throws -> [AppleHealthSync.Dose] {
        let medications = try await HKUserAnnotatedMedicationQueryDescriptor().result(for: store)
        var names: [String: String] = [:]
        for medication in medications {
            names[medication.medication.identifier.description] = medication.nickname ?? medication.medication.displayText
        }
        let query = HKSampleQueryDescriptor(
            predicates: [.sample(type: HKObjectType.medicationDoseEventType(), predicate: HKQuery.predicateForSamples(withStart: startOfDay(daysAgo: days - 1), end: nil))],
            sortDescriptors: [])
        return try await query.result(for: store).compactMap { sample -> AppleHealthSync.Dose? in
            guard let dose = sample as? HKMedicationDoseEvent, dose.logStatus == .taken || dose.logStatus == .skipped,
                  let name = names[dose.medicationConceptIdentifier.description] else { return nil }
            return AppleHealthSync.Dose(id: dose.uuid.uuidString, medicationName: name, scheduled: dose.scheduledDate,
                                        logged: dose.startDate, taken: dose.logStatus == .taken)
        }
    }

    /// Chronicles' exercise type for an Apple workout, and Apple's name for it.
    private static func activity(_ type: HKWorkoutActivityType) -> (String, String) {
        switch type {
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
    #endif
}
