import Foundation
import Testing
@testable import Smith

/// The device secret's Keychain handling. Simulator only: on a real device or the Mac the
/// test would clear the owner's own Face ID unlock.
struct DeviceSecretTests {
    #if targetEnvironment(simulator)
    @Test func readingWithNoSecretAnswersNotFound() {
        DeviceSecret.clear()
        #expect(throws: DeviceSecret.Failure.notFound) { try DeviceSecret.read() }
    }
    #endif

    @Test func failureTexts() {
        #expect(DeviceSecret.Failure.notFound.localizedDescription == "notFound")
        for other in [DeviceSecret.Failure.cancelled, .notRecognised, .biometryUnavailable, .couldNotRead(-25293)] {
            #expect(other.localizedDescription != "notFound")
        }
    }

    @Test func statusIsShapedForTheBridge() {
        let value = DeviceSecret.status().bridgeValue
        #expect(value["available"] is Bool)
        #expect(value["enrolled"] is Bool)
        #expect(["faceID", "touchID", "none"].contains(value["kind"] as? String ?? ""))
    }
}
