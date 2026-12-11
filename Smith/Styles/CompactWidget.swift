import SwiftUI

extension EnvironmentValues {
    /// Set for widgets drawn at half a phone's width (two side by side): their parts draw
    /// themselves smaller and tighter, and say less.
    @Entry var isCompactWidget = false
}
