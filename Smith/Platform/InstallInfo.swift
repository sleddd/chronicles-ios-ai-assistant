import Foundation
import CoreLocation
import Observation
import SmithCore

/// When this side-loaded install stops working (iPad, 7-day Personal Team profile).
enum InstallInfo {
    static let expiration: Date? = {
        #if os(iOS)
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>") else { return nil }
        let plistData = Data(text[start.lowerBound..<end.upperBound].utf8)
        let profile = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        return profile?["ExpirationDate"] as? Date
        #else
        return nil
        #endif
    }()
}
