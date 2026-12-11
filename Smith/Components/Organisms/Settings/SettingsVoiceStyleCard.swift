import SwiftUI
import SmithCore

/// Settings → how the companion puts things into words: one linguistic voice from the library,
/// chosen by how its sample replies read, or none. Changing it leaves the companion's name,
/// memory, personality and spoken voice exactly as they are.
struct SettingsVoiceStyleCard: View {
    @Environment(AppModel.self) private var app

    /// The situations each voice's samples answer, so every voice is read against the same two.
    static let sampleScenarioIDs = ["frustration", "amusement"]

    var body: some View {
        let settings = app.store.settings
        GlassCard(title: "How \(settings.name) speaks") {
            Caption("The same conversation, put into words differently. \(settings.name) thinks and feels the same in every one of them.",
                    size: 12, color: Theme.dim)
            if let library = LinguisticLibrary.bundled {
                VoiceStyleOption(title: "No set voice", detail: "\(settings.name)'s own words, with no style applied.",
                                 samples: [], isSelected: settings.linguisticProfileID == nil) { choose(nil, library: library) }
                ForEach(library.orderedProfiles) { profile in
                    VoiceStyleOption(title: profile.name, detail: profile.mechanism,
                                     samples: Self.sampleScenarioIDs.compactMap { scenarioID in profile.example(for: scenarioID)?.response },
                                     isSelected: settings.linguisticProfileID == profile.id) { choose(profile.id, library: library) }
                }
            } else {
                Caption("The voice library couldn't be read, so no voice is applied.", size: 12, color: Theme.amber)
            }
        }
    }

    private func choose(_ profileID: String?, library: LinguisticLibrary) {
        app.store.updateSettings { settings in
            settings.linguisticProfileID = profileID
            settings.linguisticLibraryVersion = profileID == nil ? nil : library.libraryVersion
        }
    }
}
