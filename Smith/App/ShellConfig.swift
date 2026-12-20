import Foundation
import os

/// Where the shell's settings come from: Info.plist, with launch arguments
/// (`-ChroniclesServerURL <url>`, `-selftest`, `-selftestExit`) for development.
nonisolated enum ShellConfig {
    /// The app's own origin. The Chronicles client and its `/api` live here.
    static let scheme = "smith"
    static let host = "app"
    static let origin = "\(scheme)://\(host)"

    /// The Chronicles server the `/api` proxy talks to.
    static let serverURL: URL = {
        let override = UserDefaults.standard.string(forKey: "ChroniclesServerURL")
        let fromPlist = Bundle.main.object(forInfoDictionaryKey: "ChroniclesServerURL") as? String
        let text = override ?? fromPlist ?? "http://localhost:3001"
        return URL(string: text) ?? URL(string: "http://localhost:3001")!
    }()

    /// SHA-256 of the server's public key (SPKI), base64, from Info.plist.
    /// A debug build also takes `-ChroniclesServerPins '(pin1,pin2)'` from the launch arguments.
    static let serverPins: Set<String> = {
        var pins = Bundle.main.object(forInfoDictionaryKey: "ChroniclesServerPins") as? [String] ?? []
        if isDebugBuild, let override = UserDefaults.standard.stringArray(forKey: "ChroniclesServerPins") {
            pins = override
        }
        return Set(pins.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }()

    static var serverIsLocalhost: Bool {
        let host = serverURL.host?.lowercased() ?? ""
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    /// Launched with `-selftest`: the self-test page loads instead of the app.
    static let isSelfTest = ProcessInfo.processInfo.arguments.contains("-selftest")
    /// Quit once the self-test has reported (for automated runs).
    static let selfTestExits = ProcessInfo.processInfo.arguments.contains("-selftestExit")
    /// Actually call getUserMedia in the self-test (asks for the microphone).
    static let selfTestUsesMicrophone = ProcessInfo.processInfo.arguments.contains("-selftestMic")

    /// Where the app opens: `/`, or in a debug build `-startRoute /login`.
    static let startRoute: String = {
        if isDebugBuild, let route = UserDefaults.standard.string(forKey: "startRoute"), route.hasPrefix("/") { return route }
        return "/"
    }()

    /// Debug builds launched with `-forwardConsole` print the page's console errors.
    /// Debug builds launched with `-previewTabBar` show the tab bar without signing in (for looking
    /// at it in the simulator); `-previewAssistantState listening` sets what its avatar shows.
    static let previewsTabBar = isDebugBuild && ProcessInfo.processInfo.arguments.contains("-previewTabBar")
    static let previewAssistantState: String? = isDebugBuild ? UserDefaults.standard.string(forKey: "previewAssistantState") : nil

    static let forwardsConsole = isDebugBuild && ProcessInfo.processInfo.arguments.contains("-forwardConsole")

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
}

/// Logging with one recognisable prefix, to stdout and the unified log.
nonisolated enum ShellLog {
    static let selfTestPrefix = "[SMITH-SELFTEST]"
    static let logger = Logger(subsystem: "com.fastandcurious.smith", category: "app")

    static func info(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        print("[Smith] \(message)")
    }

    static func selfTest(_ message: String) {
        logger.notice("\(selfTestPrefix, privacy: .public) \(message, privacy: .public)")
        print("\(selfTestPrefix) \(message)")
    }
}
