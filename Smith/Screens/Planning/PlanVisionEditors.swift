import SwiftUI
import SmithCore

// The vision and its areas, changed from Planning: the words of the overall vision or an area's,
// an area's photo from Chronicles' own, and a new area. Each is saved into Chronicles' one
// setting for them, read fresh first so nothing else in it changes.

/// The words of the overall vision (`area` nil) or of one area's.
struct VisionTextEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let area: String?

    @State private var text = ""
    @State private var original = ""
    @State private var isSaving = false
    @State private var problem: String?

    private var limit: Int { area == nil ? PlanningEdits.visionLimit : PlanningEdits.areaVisionLimit }

    var body: some View {
        PlanSheet(title: area.map { "\($0) vision" } ?? "Your vision", canSave: canSave, isSaving: isSaving,
                  note: app.chronicles.visionShared ? nil : lockedNote, problem: problem, onSave: save) {
            TextField("", text: $text, prompt: Text(verbatim: area == nil ? "Where you want your life to go" : "What this part of your life looks like at its best")
                .foregroundStyle(Theme.dim), axis: .vertical)
                .lineLimit(4...16)
                .textFieldStyle(.plain).font(Theme.workSans(18, .light).italic()).focusEffectDisabled()
                .fieldSurface()
                .onChange(of: text) { if text.count > limit { text = String(text.prefix(limit)) } }
            Text(verbatim: "\(text.count) of \(limit)").font(Theme.openSans(12)).foregroundStyle(Theme.soft).monospacedDigit()
        }
        .onAppear {
            let vision = app.store.snapshot?.vision
            original = (area.map { name in vision?.areas.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.vision } ?? vision?.overall) ?? ""
            text = original
        }
    }

    private var lockedNote: String {
        app.chronicles.isUnlocked ? "Your vision is kept from AI in Chronicles, so it can only be changed there." : "Unlock Smith to change your vision."
    }

    private var canSave: Bool {
        app.chronicles.visionShared && !isSaving && text.trimmingCharacters(in: .whitespacesAndNewlines) != original
    }

    private func save() {
        guard canSave else { return }
        isSaving = true; problem = nil
        let (words, areaName) = (text, area)
        Task {
            let failure = await app.chronicles.changeVision { config in
                areaName.map { PlanningEdits.withArea(config, $0, vision: words) } ?? PlanningEdits.withVision(config, words)
            }
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}

/// An area's photo: Chronicles' own photos to choose from, or none (the drawn sunrise).
struct AreaPhotoPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let area: String

    @State private var savingChoice: String?
    @State private var problem: String?

    private var server: String { app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer }
    private var current: String? {
        app.store.snapshot?.vision.areas.first { $0.name.caseInsensitiveCompare(area) == .orderedSame }?.photo
    }

    var body: some View {
        PlanSheet(title: "\(area) photo", saveLabel: nil, canSave: false, isSaving: false,
                  note: app.chronicles.visionShared ? nil : "Unlock Smith, and share your vision with AI in Chronicles, to change it.",
                  problem: problem, onSave: {}) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Theme.Space.medium)], spacing: Theme.Space.medium) {
                choice("")
                ForEach(ChroniclesWallpapers.ids, id: \.self) { choice($0) }
            }
        }
    }

    private func choice(_ photoID: String) -> some View {
        let isChosen = (current ?? "") == photoID
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { pick(photoID) } label: {
            ZStack {
                SunriseHero()
                if let address = ChroniclesWallpapers.address(photoID, server: server, thumbnail: true) {
                    AsyncImage(url: address) { phase in
                        if let photo = phase.image { Color.clear.overlay { photo.resizable().scaledToFill() }.clipped() }
                    }
                }
                if photoID.isEmpty {
                    Text("No photo").font(Theme.openSans(13, .medium)).foregroundStyle(.white).shadow(radius: 2)
                }
                if savingChoice == photoID { ProgressView().controlSize(.small) }
            }
            .frame(height: 90).frame(maxWidth: .infinity)
            .clipShape(shape)
            .overlay(shape.stroke(isChosen ? Theme.planAccent : Theme.hairline, lineWidth: isChosen ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.tap)
        .disabled(!app.chronicles.visionShared || savingChoice != nil)
        .accessibilityLabel(photoID.isEmpty ? "No photo" : "Photo \((ChroniclesWallpapers.ids.firstIndex(of: photoID) ?? 0) + 1)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func pick(_ photoID: String) {
        guard (current ?? "") != photoID else { dismiss(); return }
        savingChoice = photoID; problem = nil
        let areaName = area
        Task {
            let failure = await app.chronicles.changeVision { PlanningEdits.withArea($0, areaName, photo: photoID) }
            savingChoice = nil
            if let failure { problem = failure } else { dismiss() }
        }
    }
}

/// A new area on the Vision page (a built-in one that was hidden comes back).
struct NewAreaEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isSaving = false
    @State private var problem: String?

    var body: some View {
        PlanSheet(title: "New area", saveLabel: "Add", canSave: canSave, isSaving: isSaving,
                  note: app.chronicles.visionShared ? nil : "Unlock Smith, and share your vision with AI in Chronicles, to add an area.",
                  problem: problem, onSave: save) {
            TextField("", text: $name, prompt: Text("Name the area, like Creative life").foregroundStyle(Theme.dim))
                .textFieldStyle(.plain).font(Theme.workSans(22, .light)).focusEffectDisabled()
                .onChange(of: name) { if name.count > PlanningEdits.areaNameLimit { name = String(name.prefix(PlanningEdits.areaNameLimit)) } }
                .onSubmit(save)
                .fieldSurface()
            SmithText("It shows on your Vision page, ready for its first goal.", .detail)
        }
    }

    private var canSave: Bool { app.chronicles.visionShared && !isSaving && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save() {
        guard canSave else { return }
        isSaving = true; problem = nil
        let areaName = name
        Task {
            let failure = await app.chronicles.changeVision { PlanningEdits.addingArea($0, areaName) }
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}
