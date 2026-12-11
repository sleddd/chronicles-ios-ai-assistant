import Foundation
import Testing
@testable import SmithCore

/// Chronicles' weekly menus (Kitchen → Menu Plan) come into the snapshot by day, each meal named
/// as Chronicles shows it.
struct MenuPlanTests {
    private func parsed(days: String) throws -> ChroniclesSnapshot {
        let export = """
        {"app":"chronicles","kind":"full-export","version":1,"exportedAt":"2026-11-25T14:00:00.000Z",
         "topics":[{"id":7,"name":"Menu Plan"}],
         "entries":[{"id":900,"content":"","createdAt":"2026-11-23T10:00:00.000Z","updatedAt":"2026-11-23T10:00:00.000Z",
                     "metadata":{"_taxonomyId":7,"_customFields":{"weekStart":"2026-11-23","days":\(days)}}}],
         "settings":{}}
        """
        return try ExportParser.parse(Data(export.utf8)).snapshot
    }

    @Test func aDaysMealsAreReadInTheirOrder() throws {
        let snapshot = try parsed(days: """
        {"2026-11-25":{"breakfast":{"mealName":"Oatmeal","recipeId":null,"recipeName":""},
                       "lunch":{"mealName":"","recipeId":4,"recipeName":"Lentil soup"},
                       "dinner":{"mealName":"","recipeId":null,"recipeName":""},
                       "snack":{"mealName":"Apple","recipeId":null,"recipeName":""}}}
        """)
        let meals = try #require(snapshot.menuDays?["2026-11-25"])
        #expect(meals.map(\.slot) == ["breakfast", "lunch", "snack"])
        #expect(meals.map(\.name) == ["Oatmeal", "Lentil soup", "Apple"])
    }

    @Test func aDayWithNothingPlannedIsLeftOut() throws {
        let snapshot = try parsed(days: """
        {"2026-11-26":{"breakfast":{"mealName":"","recipeId":null,"recipeName":""}}}
        """)
        #expect(snapshot.menuDays == nil)
    }
}
