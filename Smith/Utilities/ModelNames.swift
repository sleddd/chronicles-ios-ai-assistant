import Foundation
import SmithCore

extension SmithSettings {
    /// The model a provider answers with, as it is shown: its name, or "Default model" when none was chosen.
    func modelName(for provider: AIProvider) -> String {
        switch provider {
        case .anthropic: model.label
        case .openai: openAIModel.isEmpty ? LightModels.openAI : openAIModel
        case .gemini: geminiModel.isEmpty ? "Default model" : geminiModel
        case .bedrock: "Chosen in Chronicles"
        }
    }
}
