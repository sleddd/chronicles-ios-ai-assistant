import Foundation
import SmithCore

/// Health → Reports' AI insights as saved: kept (encrypted, on this device) until made again.
struct SavedHealthInsights: Codable, Equatable {
    let result: HealthInsights.Result
    let periodLabel: String
    let madeAt: Date
}

/// Health → Reports' AI insights: the saved ones, and whether new ones are being made.
struct HealthInsightsState {
    var problem: String?
    var isWorking = false
}

extension AppModel {
    /// Insights from what Smith can see of their health, from the AI they chose. Only when asked.
    func makeHealthInsights(_ profile: HealthInsights.Profile) async {
        guard !healthInsights.isWorking else { return }
        chronicles.checkAutoLock()
        guard chronicles.isUnlocked else { healthInsights.problem = "Unlock Smith first."; return }
        if let reason = safety.unavailableReason { healthInsights.problem = reason; return }
        guard !profile.isEmpty else {
            healthInsights.problem = "There isn't enough logged in this period for insights yet."
            return
        }
        healthInsights.isWorking = true
        healthInsights.problem = nil
        defer { healthInsights.isWorking = false }
        do {
            let runner = ChatRunner(transport: APIKeys.transport(store.settings), tools: [])
            // Their name comes out of what is sent, with the other identifiers
            let names = [store.snapshot?.displayName].compactMap { $0 }
            let text = try await runner.complete(HealthInsights.request(model: store.settings.model, profile: profile, names: names))
            guard let result = HealthInsights.parse(text) else {
                healthInsights.problem = "The insights came back in a form Smith couldn't read. Try again."
                return
            }
            store.healthInsights = SavedHealthInsights(result: result, periodLabel: profile.periodLabel, madeAt: Date())
        } catch {
            healthInsights.problem = "Insights couldn't be made: \(error.localizedDescription)"
        }
    }
}
