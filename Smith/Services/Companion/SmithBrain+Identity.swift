import Foundation
import SmithCore

// The companion in conversation: its base, and what it knows about them from getting to know them.
// Nothing here shapes the companion's own interests: it forms those itself, in its memory.
extension SmithBrain {
    /// The tools in front of the model for one chat reply: the permanent ones and those used lately.
    func chatExposure(history: [JSONValue], webSearchPossible: Bool) -> ToolExposure {
        ToolExposure.forTurn(history: history, webSearchPossible: webSearchPossible)
    }
}
