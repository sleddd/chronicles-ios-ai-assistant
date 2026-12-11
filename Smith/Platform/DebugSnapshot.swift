#if DEBUG && os(macOS)
import AppKit
import SmithCore

/// Debug builds only: `--snapshot <path>` saves a picture of the main window
/// a few seconds after launch, then quits. Used to check the design.
enum DebugSnapshot {
    static func runIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--eleven-test") {
            let reportFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("eleven-test.txt")
            Task {
                var lines = ["key saved: \(ElevenLabs.apiKey != nil), length \(ElevenLabs.apiKey?.count ?? 0)"]
                for sample in ["*laughs* As you should.", "*grins* Fair point.", "*sighs happily* What a day.", "No emote here. *a.b* *x*"] {
                    lines.append("tags: \(sample) → \(VoiceIO.speakable(VoiceIO.withAudioTags(sample)))")
                }
                if let key = ElevenLabs.apiKey {
                    do {
                        let voices = try await ElevenLabs.voices(key: key)
                        lines.append("voices: \(voices.count)")
                        lines.append("first: \(voices.prefix(3).map(\.name).joined(separator: ", "))")
                        if let voice = voices.first {
                            for model in ElevenLabs.Model.allCases {
                                do {
                                    let audio = try await ElevenLabs.speech("[laughs] As you should.", voice: voice.id, model: model, previous: "Good morning.", key: key)
                                    lines.append("\(model.rawValue): \(audio.count) bytes")
                                } catch { lines.append("\(model.rawValue): \(error.localizedDescription)") }
                            }
                        }
                    } catch { lines.append("error: \(error.localizedDescription) | \(error)") }
                }
                try? lines.joined(separator: "\n").write(to: reportFile, atomically: true, encoding: .utf8)
                exit(0)
            }
            return
        }
        if let flag = arguments.firstIndex(of: "--design-preview"), arguments.indices.contains(flag + 1) {
            // The app is sandboxed: the picture is written in its own temporary folder
            let path = NSTemporaryDirectory() + arguments[flag + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                DesignPreview.save(to: path)
                exit(0)
            }
            return
        }
        if arguments.contains("--set-stats-hidden") {
            Task { @MainActor in
                AppModel.shared.store.updateLocalSettings { settings in settings.statsHidden = true }
                try? await Task.sleep(for: .seconds(1))
                exit(0)
            }
            return
        }
        if arguments.contains("--letter-test") {
            let reportFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("letter-test.txt")
            Task { @MainActor in
                let app = AppModel.shared
                let speaker = app.henrySpeaker
                var lines = ["speaker: \(speaker)", "muted: \(app.store.settings.muted)"]
                let text = (app.store.letters.sorted { $0.date > $1.date }.first?.text) ?? "My dear,\n\nToday was long. I thought of you often.\n\nYours,\nSmith"
                lines.append("letter chars: \(text.count)")
                let start = Date()
                func elapsed() -> String { String(format: "%5.2fs", Date().timeIntervalSince(start)) }
                app.voice.preview(speaker, text: text)
                lines.append("\(elapsed()) after preview: state \(app.voice.state) preparing \(app.voice.preparing)")
                var last = ""
                for _ in 0..<240 {
                    let now = "state \(app.voice.state) preparing \(app.voice.preparing) level>0 \(app.voice.level > 0.01) err \(app.voice.lastVoiceError ?? "-")"
                    if now != last { lines.append("\(elapsed()) \(now)"); last = now }
                    if app.voice.state == .idle, Date().timeIntervalSince(start) > 2 { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                lines.append("trace: " + app.voice.trace.joined(separator: " | "))
                try? lines.joined(separator: "\n").write(to: reportFile, atomically: true, encoding: .utf8)
                exit(0)
            }
            return
        }
        if arguments.contains("--data-test") {
            let reportFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("data-test.txt")
            Task { @MainActor in
                let app = AppModel.shared
                var lines: [String] = []
                if let snapshot = app.store.snapshot {
                    lines.append("exportedAt \(snapshot.exportedAt)")
                    lines.append("tasks \(snapshot.tasks.count) open \(snapshot.tasks.filter(\.isOpen).count) scheduled \(snapshot.tasks.filter { $0.scheduledDate != nil }.count)")
                    lines.append("goals \(snapshot.goals.count) statuses \(Set(snapshot.goals.map(\.status)))")
                    let overview = app.brain.context().overview
                    lines.append("today \(overview?.today ?? "-") tasksToday \(overview?.tasksToday.count ?? -1) open \(overview?.openTasksToday ?? -1) overdue \(overview?.overdue.count ?? -1) deadlines \(overview?.deadlinesSoon.count ?? -1) events \(overview?.events.count ?? -1)")
                    lines.append("sample dates: \(snapshot.tasks.prefix(8).map { task in "\(task.scheduledDate ?? "nil")/\(task.deadline ?? "nil")/\(task.status.rawValue)" })")
                } else { lines.append("no snapshot") }
                lines.append("chronicles state: \(app.chronicles.state) email saved: \(app.store.settings.chroniclesEmail != nil) quickUnlock: \(app.store.settings.quickUnlock)")
                await app.weather.refresh(fahrenheit: app.store.settings.fahrenheit, force: true)
                lines.append("weather: \(app.weather.report.map { report in "\(report.chip) \(report.description)" } ?? "nil") problem: \(app.weather.problem ?? "-") place: \(app.weather.placeName ?? "-") source: \(app.store.settings.weatherSource)")
                try? lines.joined(separator: "\n").write(to: reportFile, atomically: true, encoding: .utf8)
                exit(0)
            }
            return
        }
        if arguments.contains("--se-test") {
            let reportFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("se-test.txt")
            var lines = ["available: \(SecureEnclaveVault.isAvailable)"]
            do {
                let sealed = try SecureEnclaveVault.seal(Data("probe".utf8), lock: .device)
                lines.append("sealed: \(sealed.count) bytes")
                lines.append("opened: \(String(data: try SecureEnclaveVault.open(sealed, lock: .device), encoding: .utf8) ?? "nil")")
            } catch { lines.append("error: \(error)") }
            try? lines.joined(separator: "\n").write(to: reportFile, atomically: true, encoding: .utf8)
            exit(0)
        }
        if let flagIndex = arguments.firstIndex(of: "--keychain-test"), flagIndex + 1 < arguments.count {
            let reportFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("keychain-test.txt")
            var lines: [String] = []
            if arguments[flagIndex + 1] == "write" {
                lines.append("set: \(Keychain.set(Data("hello".utf8), for: "self-test")) status \(Keychain.lastError)")
                EncryptedFile.write(["probe": "ok"], "self-test.smith")
            }
            lines.append("read: \(Keychain.data("self-test").flatMap { String(data: $0, encoding: .utf8) } ?? "nil")")
            lines.append("file: \(EncryptedFile.read([String: String].self, "self-test.smith")?["probe"] ?? "nil")")
            try? lines.joined(separator: "\n").write(to: reportFile, atomically: true, encoding: .utf8)
            exit(0)
        }
        guard let flagIndex = arguments.firstIndex(of: "--snapshot"), flagIndex + 1 < arguments.count else { return }
        let path = arguments[flagIndex + 1]
        let sheet = arguments.firstIndex(of: "--sheet").flatMap { sheetFlag in sheetFlag + 1 < arguments.count ? arguments[sheetFlag + 1] : nil }
        Task { @MainActor in
            if arguments.contains("--home-demo") || arguments.contains("--page") || arguments.contains("--resources-demo") {
                AppModel.shared.chronicles.debugShowAsUnlocked()
            }
            if arguments.contains("--home-demo") { AppModel.shared.safety.debugSkipConsent() }
            // Screenshots only: the stats shown or hidden, put back to what you had afterwards
            let statsBefore = AppModel.shared.store.settings.statsHidden
            if arguments.contains("--stats-hidden") { AppModel.shared.store.updateLocalSettings { settings in settings.statsHidden = true } }
            if arguments.contains("--stats-shown") { AppModel.shared.store.updateLocalSettings { settings in settings.statsHidden = false } }
            if let pageFlag = arguments.firstIndex(of: "--page"), pageFlag + 1 < arguments.count {
                AppModel.shared.safety.debugSkipConsent()
                switch arguments[pageFlag + 1] {
                case "letters": AppModel.shared.page = .letters
                case "box": AppModel.shared.page = .letters; AppModel.shared.lettersBoxOpen = true
                case "goals": AppModel.shared.page = .goals
                case "me": AppModel.shared.page = .aboutMe
                case "today": AppModel.shared.page = .today
                default: AppModel.shared.page = .settings
                }
            }
            if arguments.contains("--resources-demo") {
                AppModel.shared.safety.debugSkipConsent()
                if !arguments.contains("--no-fill") { AppModel.shared.brain.debugFill() }
                AppModel.shared.brain.showResources(RiskResult(rating: .elevated, kind: .suicide))
                AppModel.shared.showChat = true
            }
            if arguments.contains("--chat-demo") {
                AppModel.shared.chronicles.debugShowAsUnlocked()
                AppModel.shared.safety.debugSkipConsent()
                AppModel.shared.brain.debugFill()
                AppModel.shared.showChat = true
            }
            if arguments.contains("--connect") {
                try? await Task.sleep(for: .seconds(1))
                var log: [String] = []
                @MainActor func windowStatus() -> String {
                    NSApp.windows.filter { $0.className.contains("AppKitWindow") }.map { window in
                        "visible \(window.isVisible) key \(window.isKeyWindow) mini \(window.isMiniaturized) hidden \(NSApp.isHidden) active \(NSApp.isActive)"
                    }.joined(separator: ", ")
                }
                NSApp.windows.first { $0.className.contains("AppKitWindow") }?.makeKeyAndOrderFront(nil)
                NSApp.activate()
                try? await Task.sleep(for: .milliseconds(500))
                log.append("before: \(windowStatus())")
                AppModel.shared.chronicles.beginSetup()
                for tick in 0..<24 { try? await Task.sleep(for: .milliseconds(500)); log.append("\(tick): state \(AppModel.shared.chronicles.state) \(windowStatus())") }
                try? log.joined(separator: "\n").write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("connect-log.txt"), atomically: true, encoding: .utf8)
            }
            if arguments.contains("--no-name") {
                try? await Task.sleep(for: .seconds(1))
                AppModel.shared.brain.debugSetHeadline("It's late. Anything on your mind?")
            }
            if let listenFlag = arguments.firstIndex(of: "--fake-listen"), listenFlag + 1 < arguments.count {
                try? await Task.sleep(for: .seconds(1))
                AppModel.shared.voice.fakeListening(arguments[listenFlag + 1])
            }
            let pages: [String: AppModel.Page] = ["today": .today, "goals": .goals, "me": .aboutMe, "letters": .letters, "settings": .settings]
            if let sheet, let page = pages[sheet] {
                try? await Task.sleep(for: .seconds(1.5))
                AppModel.shared.page = page
            }
            try? await Task.sleep(for: .seconds(arguments.contains("--slow") ? 9 : 4))
            let window = NSApp.windows.filter { $0.isVisible && $0.frame.height > 200 }.max { $0.orderedIndex > $1.orderedIndex }
            guard let view = window?.contentView?.superview ?? window?.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                let info = NSApp.windows.map { listedWindow in "\(listedWindow.className) visible \(listedWindow.isVisible) \(listedWindow.frame)" }.joined(separator: "\n")
                try? info.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("snapshot-fail.txt"), atomically: true, encoding: .utf8)
                exit(1)
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent((path as NSString).lastPathComponent))
            if AppModel.shared.store.settings.statsHidden != statsBefore {
                AppModel.shared.store.updateLocalSettings { settings in settings.statsHidden = statsBefore }
            }
            exit(0)
        }
    }
}
#endif
