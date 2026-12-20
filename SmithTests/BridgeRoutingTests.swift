import Foundation
import Testing
@testable import Smith

/// A stand-in for the native features, recording what the bridge asked of it.
@MainActor
final class FakeBridgeServices: BridgeServices {
    var sendEvent: ((String, [String: Any]) -> Void)?
    var calls: [String] = []
    var healthAvailable = true
    var speechSupported = true
    var readSecretFailure: Error?
    var receivedReminders: [NativeReminder] = []
    var readDaysRange: (from: String, to: String)?

    var biometricStatus: [String: Any] {
        calls.append("biometric.status")
        return ["available": true, "kind": "faceID", "enrolled": true]
    }
    func saveSecret() async throws -> String { calls.append("saveSecret"); return Data(repeating: 7, count: 32).base64EncodedString() }
    func readSecret() async throws -> String {
        calls.append("readSecret")
        if let readSecretFailure { throw readSecretFailure }
        return Data(repeating: 7, count: 32).base64EncodedString()
    }
    func clearSecret() { calls.append("clearSecret") }
    func healthStatus() async -> [String: Any] { calls.append("healthStatus"); return ["available": healthAvailable, "authorized": false] }
    func healthAuthorize() async throws -> [String: Any] { calls.append("healthAuthorize"); return ["available": healthAvailable, "authorized": true] }
    func healthReadDays(from: String, to: String) async throws -> [[String: Any]] {
        calls.append("healthReadDays")
        readDaysRange = (from, to)
        return [["date": from, "steps": 100.0]]
    }
    func reminderPermission() async -> String { calls.append("reminderPermission"); return "notDetermined" }
    func requestReminderPermission() async -> String { calls.append("requestReminderPermission"); return "granted" }
    func replaceReminders(_ reminders: [NativeReminder]) async -> [String: Any] {
        calls.append("replaceReminders")
        receivedReminders = reminders
        return ["scheduled": reminders.count, "permission": "granted"]
    }
    func startSpeech(mayAskPermission: Bool) async throws { calls.append("startSpeech") }
    func stopSpeech() -> String { calls.append("stopSpeech"); return "hello" }
}

@MainActor
struct BridgeRoutingTests {
    let services = FakeBridgeServices()
    var bridge: Bridge { Bridge(services: services) }

    @Test func biometricMethodsReachTheirService() async throws {
        let bridge = self.bridge
        let status = try await bridge.handle(method: "biometric.status", params: [:]) as? [String: Any]
        #expect(status?["kind"] as? String == "faceID")
        let saved = try await bridge.handle(method: "biometric.saveSecret", params: [:]) as? [String: Any]
        #expect(Data(base64Encoded: saved?["secret"] as? String ?? "")?.count == 32)
        let read = try await bridge.handle(method: "biometric.readSecret", params: [:]) as? [String: Any]
        #expect(read?["secret"] as? String == saved?["secret"] as? String)
        _ = try await bridge.handle(method: "biometric.clear", params: [:])
        #expect(services.calls == ["biometric.status", "saveSecret", "readSecret", "clearSecret"])
    }

    @Test func aMissingSecretAnswersNotFound() async {
        services.readSecretFailure = DeviceSecret.Failure.notFound
        let bridge = self.bridge
        do {
            _ = try await bridge.handle(method: "biometric.readSecret", params: [:])
            Issue.record("answered with a secret")
        } catch {
            // Chronicles deletes its wrap on exactly this text
            #expect(error.localizedDescription == "notFound")
        }
        #expect(DeviceSecret.Failure.cancelled.localizedDescription != "notFound")
    }

    @Test func healthMethods() async throws {
        let bridge = self.bridge
        let status = try await bridge.handle(method: "health.status", params: [:]) as? [String: Any]
        #expect(status?["available"] as? Bool == true)
        _ = try await bridge.handle(method: "health.authorize", params: [:])
        let days = try await bridge.handle(method: "health.readDays", params: ["from": "2026-12-01", "to": "2026-12-07"]) as? [[String: Any]]
        #expect(days?.first?["date"] as? String == "2026-12-01")
        #expect(services.readDaysRange?.to == "2026-12-07")
        await #expect(throws: Bridge.BridgeError.self) {
            try await bridge.handle(method: "health.readDays", params: ["from": "2026-12-01"])
        }
    }

    @Test func remindersAreReadAndPassedOn() async throws {
        let bridge = self.bridge
        #expect(try await bridge.handle(method: "reminders.permission", params: [:]) as? String == "notDetermined")
        let result = try await bridge.handle(method: "reminders.replaceAll", params: ["items": [
            ["id": "a", "title": "Take a walk", "fireAt": "2030-01-01T09:00:00Z"],
            ["id": "b", "title": "Missing time"],
            "not an item",
        ]]) as? [String: Any]
        #expect(services.receivedReminders.map(\.id) == ["a"])
        #expect(result?["scheduled"] as? Int == 1)
        // An empty list is a real request: it clears them
        _ = try await bridge.handle(method: "reminders.replaceAll", params: ["items": [Any]()])
        #expect(services.receivedReminders.isEmpty)
        await #expect(throws: Bridge.BridgeError.self) {
            try await bridge.handle(method: "reminders.replaceAll", params: [:])
        }
    }

    @Test func speechStartsAndStops() async throws {
        let bridge = self.bridge
        _ = try await bridge.handle(method: "speech.start", params: [:])
        let stopped = try await bridge.handle(method: "speech.stop", params: [:]) as? [String: Any]
        #expect(stopped?["text"] as? String == "hello")
        #expect(services.calls == ["startSpeech", "stopSpeech"])
    }

    @Test func speechIsRefusedWhereItIsNotSupported() async {
        services.speechSupported = false
        let bridge = self.bridge
        await #expect(throws: Bridge.BridgeError.self) {
            try await bridge.handle(method: "speech.start", params: [:])
        }
        #expect(services.calls.isEmpty)
    }

    @Test func navigationAndUnknownMethods() async throws {
        let bridge = self.bridge
        var reported: String?
        bridge.onRouteChange = { reported = $0 }
        _ = try await bridge.handle(method: "nav.setRoute", params: ["route": "/journal"])
        #expect(reported == "/journal")
        await #expect(throws: Bridge.BridgeError.self) {
            try await bridge.handle(method: "nav.setRoute", params: ["route": "journal"])
        }
        await #expect(throws: Bridge.BridgeError.self) {
            try await bridge.handle(method: "nope.nothing", params: [:])
        }
        await #expect(throws: Bridge.BridgeError.self) {
            try await bridge.handle(method: "links.open", params: [:])
        }
    }

    @Test func eventsFromServicesReachTheBridge() {
        _ = bridge
        // The bridge installs its event sender on the services it is given
        #expect(services.sendEvent != nil)
    }

    @Test func featuresPerPlatform() {
        let phone = Bridge.features(platform: "ios", healthAvailable: true, speechSupported: true)
        #expect(Set(phone) == ["biometric", "reminders", "speech", "share", "links", "audio", "haptics", "health", "tabs"])
        let pad = Bridge.features(platform: "ipados", healthAvailable: true, speechSupported: true)
        #expect(!pad.contains("tabs"))
        #expect(pad.contains("health"))
        let mac = Bridge.features(platform: "macos", healthAvailable: false, speechSupported: true)
        #expect(!mac.contains("health"))
        #expect(!mac.contains("tabs"))
        #expect(!mac.contains("haptics"))
        let noHealthKit = Bridge.features(platform: "ios", healthAvailable: false, speechSupported: false)
        #expect(!noHealthKit.contains("health"))
        #expect(!noHealthKit.contains("speech"))
    }

    @Test func tabsFollowTheRoute() {
        #expect(PhoneTabBar.selectedRoute(for: "/dashboard") == "/dashboard")
        #expect(PhoneTabBar.selectedRoute(for: "/journal?entry=4") == "/journal")
        #expect(PhoneTabBar.selectedRoute(for: "/assistant/letters") == "/assistant")
        #expect(PhoneTabBar.selectedRoute(for: "/more") == "/more")
        // The Kitchen's weekly menu is not More
        #expect(PhoneTabBar.selectedRoute(for: "/menu") == nil)
        #expect(PhoneTabBar.selectedRoute(for: "/journalist") == nil)
        #expect(!PhoneTabBar.tabs.contains { $0.route == "/menu" })
    }

    @Test func pageColoursAreReadStrictly() {
        let teal = PageColor.components("#23706e")
        #expect(teal?.0 == 35.0 / 255)
        #expect(teal?.1 == 112.0 / 255)
        #expect(teal?.2 == 110.0 / 255)
        let white = PageColor.components("#fff")
        #expect(white?.0 == 1.0)
        #expect(white?.2 == 1.0)
        let rgb = PageColor.components(" rgb(52, 165, 162) ")
        #expect(rgb?.0 == 52.0 / 255)
        #expect(PageColor.components("") == nil)
        #expect(PageColor.components("red") == nil)
        #expect(PageColor.components("#12345") == nil)
        #expect(PageColor.components("rgb(300, 0, 0)") == nil)
    }

    @Test func theLookReachesTheShell() async throws {
        let bridge = self.bridge
        var look: (String, String)?
        bridge.onLookChange = { look = ($0, $1) }
        _ = try await bridge.handle(method: "shell.look", params: ["theme": "dark", "accent": "#34a5a2"])
        #expect(look?.0 == "dark")
        #expect(look?.1 == "#34a5a2")
    }
}
