import SwiftUI
import SmithCore

/// Goals: the vision, each goal in progress with its tasks and milestones, and the areas.
struct GoalsSheet: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        GlassSheet(title: "Goals") {
            if let s = app.store.snapshot {
                if let v = s.vision.overall {
                    SectionLabel("Vision")
                    Text(v).font(Theme.rounded(17)).lineSpacing(8)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 24)
                }
                ForEach(s.goals.filter { $0.status != "completed" }) { g in
                    let tasks = s.tasks.filter { $0.goalID == g.id }
                    let done = tasks.filter { !$0.isOpen }.count
                    GlassCard {
                        HStack {
                            Text(g.title).font(Theme.rounded(16, .regular))
                            Spacer()
                            Caption(g.status.replacingOccurrences(of: "_", with: " "), size: 8.5)
                        }
                        if !tasks.isEmpty {
                            ProgressView(value: Double(done), total: Double(tasks.count)).tint(Theme.violet)
                            Text("\(done) of \(tasks.count) tasks done").font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                        }
                        ForEach(s.milestones.filter { $0.goalID == g.id }) { m in
                            HStack {
                                Image(systemName: m.status == "completed" ? "checkmark.seal.fill" : "flag").foregroundStyle(Theme.dim)
                                Text(m.title).font(Theme.rounded(13))
                                Spacer()
                                if let t = m.targetDate { Text(Day.short(t)).font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
                            }
                        }
                        if let t = g.targetDate { Caption("Target \(Day.short(t))", size: 8.5, color: Theme.faint) }
                    }
                    .padding(.bottom, 8)
                }
                let areas = s.vision.areas.filter { $0.vision != nil }
                if !areas.isEmpty {
                    SectionLabel("Areas")
                    ForEach(areas, id: \.name) { a in
                        GlassCard { Caption(a.name, size: 9); Text(a.vision ?? "").font(Theme.rounded(14)) }.padding(.bottom, 6)
                    }
                }
            } else {
                Text("Connect to Chronicles, or import an export, to see your goals here.").foregroundStyle(Theme.dim).padding(.top, 20)
            }
        }
    }
}
