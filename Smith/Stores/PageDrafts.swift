import Foundation
import SmithCore

/// What's typed on the Letters, Reminders and Today pages. Kept with the app, not the page:
/// a page is rebuilt each time its tab is opened, and a half-written letter must survive that.
struct PageDrafts: Codable, Equatable {
    var letter = ""
    var reminder = ""
    var priority = ""
    var win = ""
    var shoppingItem = ""
}
