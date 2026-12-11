import SwiftUI
import SmithCore

/// Goals: the vision, each goal in progress with its tasks and milestones, and the areas.
struct GoalsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        GlassSheet(title: "Goals") {
            if let snapshot = app.store.snapshot {
                if let vision = snapshot.vision.overall {
                    SectionLabel("Vision")
                    Text(vision).font(Theme.rounded(17)).lineSpacing(8)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 24)
                }
                ForEach(snapshot.goals.filter { $0.status != "completed" }) { goal in
                    let tasks = snapshot.tasks.filter { $0.goalID == goal.id }
                    let done = tasks.filter { !$0.isOpen }.count
                    GlassCard {
                        HStack {
                            Text(goal.title).font(Theme.rounded(16, .regular))
                            Spacer()
                            Caption(goal.status.replacingOccurrences(of: "_", with: " "), size: 8.5)
                        }
                        if !tasks.isEmpty {
                            ProgressView(value: Double(done), total: Double(tasks.count)).tint(Theme.planAccent)
                            Text("\(done) of \(tasks.count) tasks done").font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                        }
                        ForEach(snapshot.milestones.filter { $0.goalID == goal.id }) { milestone in
                            HStack {
                                Image(systemName: milestone.status == "completed" ? "checkmark.seal.fill" : "flag").foregroundStyle(Theme.dim)
                                Text(milestone.title).font(Theme.rounded(13))
                                Spacer()
                                if let targetDate = milestone.targetDate { Text(Day.short(targetDate)).font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
                            }
                        }
                        if let targetDate = goal.targetDate { Caption("Target \(Day.short(targetDate))", size: 8.5, color: Theme.faint) }
                    }
                    .padding(.bottom, 8)
                }
                let areas = snapshot.vision.areas.filter { $0.vision != nil }
                if !areas.isEmpty {
                    SectionLabel("Areas")
                    ForEach(areas, id: \.name) { area in
                        GlassCard { Caption(area.name, size: 9); Text(area.vision ?? "").font(Theme.rounded(14)) }.padding(.bottom, 6)
                    }
                }
            } else {
                Text("Connect to Chronicles, or import an export, to see your goals here.").foregroundStyle(Theme.dim).padding(.top, 20)
            }
        }
    }
}
