import Foundation
import CoreLocation
import Observation
import SmithCore

/// Weather from Open-Meteo using an approximate location.
@MainActor @Observable
final class WeatherService: NSObject, CLLocationManagerDelegate {
    private(set) var report: WeatherReport?
    private(set) var lastFetch: Date?
    private let manager = CLLocationManager()
    private var waiters: [CheckedContinuation<CLLocation?, Never>] = []
    private var locationRound = 0

    private func finishLocation(_ foundLocation: CLLocation?) {
        let waiting = waiters
        waiters = []
        locationRound += 1
        for continuation in waiting { continuation.resume(returning: foundLocation) }
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    /// Where to get the weather for (Settings → Weather): a place, or nil for this device's location.
    var placeProvider: () -> HomePlace? = { nil }
    /// Where `report` is for ("Portland", "This device’s location"): set with it, never ahead of it.
    private(set) var placeName: String?
    private(set) var problem: String?
    /// Which place, and which unit (°F or °C), `report` is for.
    private var lastKey: String?

    /// A report this old is no longer offered as the weather when a newer one can't be had.
    private static let tooOld: TimeInterval = 3 * 3600
    /// A location fix younger than this is used as it is.
    private static let locationFreshFor: TimeInterval = 3600
    /// An unanswered location request (a permission prompt left open) is given up after this.
    private static let locationTimeout = Duration.seconds(10)
    /// Older than this, a report is given with the time it is from.
    private static let current: TimeInterval = 30 * 60
    /// A report newer than this is used again rather than fetched afresh.
    private static let reuseWithin: TimeInterval = 15 * 60
    /// The key UserDefaults holds the °F choice under (for the weather tool, off the settings).
    static let fahrenheitDefaultsKey = "fahrenheit"

    /// The place and the unit: a report in °C is never given once °F is chosen, or the other way.
    private func cacheKey(fahrenheit: Bool) -> String {
        let place = placeProvider().map { place in "\(place.latitude),\(place.longitude)" } ?? "device"
        return place + (fahrenheit ? "|F" : "|C")
    }

    func refresh(fahrenheit: Bool, force: Bool = false) async {
        let place = placeProvider()
        let key = cacheKey(fahrenheit: fahrenheit)
        if !force, key == lastKey, let lastFetch, Date().timeIntervalSince(lastFetch) < Self.reuseWithin, report != nil { return }
        let latitude: Double, longitude: Double, name: String
        if let place {
            latitude = place.latitude; longitude = place.longitude; name = place.name
        } else if let deviceLocation = await location() {
            latitude = deviceLocation.coordinate.latitude; longitude = deviceLocation.coordinate.longitude; name = "This device’s location"
        } else {
            failed(for: key, "Smith doesn’t know where you are. Choose a place in Settings → Weather, or allow Location for Smith.")
            return
        }
        do {
            report = try await OpenMeteo.fetch(latitude: latitude, longitude: longitude, fahrenheit: fahrenheit)
            placeName = name; lastFetch = Date(); lastKey = key; problem = nil
        } catch {
            failed(for: key, "The weather service didn’t answer.")
        }
    }

    /// No new report for this place. One held for another place, or from hours ago, is
    /// dropped: it must not be given as this place's weather now.
    private func failed(for key: String, _ why: String) {
        problem = why
        let stale = lastFetch.map { fetchedAt in Date().timeIntervalSince(fetchedAt) > Self.tooOld } ?? true
        if key != lastKey || stale { report = nil; placeName = nil; lastFetch = nil; lastKey = nil }
    }

    func fetchLine() async throws -> String {
        let fahrenheit = UserDefaults.standard.bool(forKey: Self.fahrenheitDefaultsKey)
        await refresh(fahrenheit: fahrenheit)
        guard let report, let lastFetch, lastKey == cacheKey(fahrenheit: fahrenheit) else { return problem ?? "Weather isn't available right now." }
        let place = placeName ?? "your place"
        // The latest try failed and this is from a while ago: said so, with its time
        if problem != nil, Date().timeIntervalSince(lastFetch) > Self.current {
            let time = lastFetch.formatted(date: .omitted, time: .shortened)
            return "In \(place), as of \(time) (the weather service didn't answer just now): \(report.line)"
        }
        return "In \(place): \(report.line)"
    }

    private func location() async -> CLLocation? {
        if let lastKnown = manager.location, Date().timeIntervalSince(lastKnown.timestamp) < Self.locationFreshFor { return lastKnown }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted: return nil
        default: break
        }
        return await withCheckedContinuation { continuation in
            // Several can ask at once (launch, Settings, the weather tool): all are answered together
            waiters.append(continuation)
            guard waiters.count == 1 else { return }
            manager.requestLocation()
            // An unanswered permission prompt sends nothing back: don't wait on it for ever
            let requestRound = locationRound
            Task { [weak self] in
                try? await Task.sleep(for: Self.locationTimeout)
                guard let self, self.locationRound == requestRound else { return }
                self.finishLocation(self.manager.location)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in self.finishLocation(latest) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finishLocation(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let denied = manager.authorizationStatus == .denied
        Task { @MainActor in
            if denied, !self.waiters.isEmpty { self.finishLocation(nil) }
        }
    }
}
