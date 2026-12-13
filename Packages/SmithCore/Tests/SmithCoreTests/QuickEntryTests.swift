import Testing
import Foundation
@testable import SmithCore

@Suite struct QuickEntryTests {
    let bookFields = [
        TopicField(id: "1", label: "Title", type: .text),
        TopicField(id: "2", label: "author", type: .text),
        TopicField(id: "3", label: "Rating", type: .number),
        TopicField(id: "4", label: "Finished", type: .boolean),
        TopicField(id: "5", label: "Favourite quote", type: .text),
    ]

    @Test func kindsByTopicName() {
        #expect(EntryKind.of(topicName: " Meals ") == .food)
        #expect(EntryKind.of(topicName: "Shopping List") == .shoppingList)
        #expect(EntryKind.of(topicName: "Timesheet") == .timeTracking)
        #expect(EntryKind.of(topicName: "Time tracker") == .timeTracking)
        #expect(EntryKind.of(topicName: "Journal") == nil)
        #expect(EntryKind.of(topicName: "Books") == nil)
        #expect(EntryKind.task.nameField == "taskDescription")
        #expect(EntryKind.wellness.hidesText)
    }

    @Test func fieldsReadDefensively() {
        let setting: JSONValue = [
            "12": [["id": "1", "label": "Title", "type": "text"], ["id": "2", "label": "Odd", "type": "rating"], ["label": "No id", "type": "text"]],
            "not-a-topic": [["id": "1", "label": "X", "type": "text"]],
        ]
        let parsed = TopicFields.parse(setting)
        #expect(parsed == ["12": [TopicField(id: "1", label: "Title", type: .text)]])
        #expect(TopicFields.titleField(of: bookFields)?.id == "1")
        #expect(TopicFields.titleField(of: Array(bookFields.dropFirst())) == nil)
        #expect(bookFields[1].displayLabel == "Author")
        #expect(bookFields[4].isLongText && bookFields[4].isQuote)
    }

    @Test func numbersAsChroniclesKeepsThem() {
        #expect(TopicFields.numberValue("4") == .number(4))
        #expect(TopicFields.numberValue("a3.5b") == .number(3.5))
        #expect(TopicFields.numberValue("") == .string(""))
        #expect(TopicFields.numberValue("-") == .string("-"))
        #expect(TopicFields.displayText(.number(4)) == "4")
        #expect(TopicFields.displayText(.number(4.5)) == "4.5")
    }

    @Test func textTopicWithTags() throws {
        let input = EntryInput(topicID: 3, topicName: "Journal", text: "A good day\nWalked by the river", tags: ["walks"])
        let composed = try #require(EntryComposer.compose(input, fields: []))
        #expect(composed.content == "<p>A good day</p><p>Walked by the river</p>")
        #expect(composed.metadata["_taxonomyId"] == .number(3))
        #expect(composed.metadata["_customFields"]?["tags"] == ["walks"])
    }

    @Test func nothingToSave() {
        #expect(EntryComposer.compose(EntryInput(topicID: 3, topicName: "Journal", text: "  \n "), fields: []) == nil)
        #expect(EntryComposer.compose(EntryInput(topicID: 3, topicName: "Task", kindFields: ["isBacklog": true]), fields: []) == nil)
    }

    @Test func nameLedKindCopiesItsName() throws {
        let input = EntryInput(topicID: 7, topicName: "Task", text: "  Call   the vet \nabout Tuesday", tags: ["ignored"])
        let composed = try #require(EntryComposer.compose(input, fields: []))
        let fields = composed.metadata["_customFields"]
        #expect(fields?["taskDescription"] == .string("Call the vet"))
        #expect(fields?["isBacklog"] == .bool(true))
        #expect(fields?["tags"] == nil)
    }

    @Test func ownFieldsOnlyMakeTheText() throws {
        let input = EntryInput(topicID: 9, topicName: "Books", fieldValues: [
            "1": "Dune", "2": "Frank Herbert", "3": .number(5), "4": true, "5": "  ", "gone": "x",
        ])
        let composed = try #require(EntryComposer.compose(input, fields: bookFields))
        #expect(composed.content == "<p>Dune · Frank Herbert · 5</p>")
        #expect(composed.metadata["_customFields"]?["_userFields"] == ["1": "Dune", "2": "Frank Herbert", "3": .number(5), "4": true])
    }

    @Test func titleFieldIsTheFirstLine() throws {
        let input = EntryInput(topicID: 9, topicName: "Books", text: "Dune\nRead it twice", fieldValues: ["2": "Frank Herbert"])
        let composed = try #require(EntryComposer.compose(input, fields: bookFields))
        #expect(composed.content == "<p>Dune</p><p>Read it twice</p>")
        #expect(composed.metadata["_customFields"]?["_userFields"] == ["1": "Dune", "2": "Frank Herbert"])
    }

    @Test func snapshotKeepsVisibleTopicsFieldsOnly() throws {
        let document: JSONValue = [
            "app": "chronicles", "kind": "full-export", "version": 1, "exportedAt": "2026-12-10T12:00:00.000Z",
            "entries": [], "topics": [["id": 4, "name": "Books"], ["id": 5, "name": "Private"]],
            "settings": [
                "topicCustomFields": ["4": [["id": "1", "label": "Author", "type": "text"]], "5": [["id": "1", "label": "Secret", "type": "text"]], "6": [["id": "1", "label": "Gone", "type": "text"]]],
                "aiPrivacy": ["appEnabled": true, "hiddenTopicIds": [5], "hiddenFeatures": []],
            ],
        ]
        let parsed = try ExportParser.parse(document)
        #expect(parsed.snapshot.topicFields == ["4": [TopicField(id: "1", label: "Author", type: .text)]])
    }

    @Test func kindFormsAndDefaults() throws {
        #expect(KindForms.rows(for: .event)?.map(\.label) == ["When", "Repeats", "Where", "Notes"])
        #expect(KindForms.rows(for: .meeting)?.first?.label == "About")
        #expect(EntryKind.allCases.allSatisfy { kind in KindForms.rows(for: kind) != nil }, "every kind has its form in the quick entry")
        let input = EntryInput(topicID: 5, topicName: "Event", text: "Dinner at Ana's", kindFields: ["startDate": "2026-12-12", "startTime": "19:00"])
        let fields = try #require(EntryComposer.compose(input, fields: [])?.metadata["_customFields"])
        #expect(fields["eventName"] == "Dinner at Ana's")
        #expect(fields["startDate"] == "2026-12-12")
        #expect(fields["endDate"] == "")
        #expect(fields["location"] == "")
    }

    @Test func exerciseTextFromItsFields() throws {
        let input = EntryInput(topicID: 6, topicName: "Exercise", kindFields: ["exerciseType": "cycling", "duration": "30", "distance": "5", "distanceUnit": "km"])
        let composed = try #require(EntryComposer.compose(input, fields: []))
        #expect(composed.content == "<p>Cycling · 30 min · 5 km</p>")
        #expect(composed.metadata["_customFields"]?["intensity"] == "medium")
        // Nothing touched: nothing to save
        #expect(EntryComposer.compose(EntryInput(topicID: 6, topicName: "Exercise"), fields: []) == nil)
    }

    @Test func statusesAndConditions() {
        #expect(KindForms.taskStatus(["isBacklog": true]) == "backlog")
        #expect(KindForms.taskStatus(["isInReview": true]) == "in_progress")
        #expect(KindForms.taskFields(for: "done")["isCompleted"] == .bool(true))
        #expect(KindForms.severityWord(3) == "Mild" && KindForms.severityWord(6) == "Moderate" && KindForms.severityWord(7) == "Severe")
        #expect(KindCondition.notEquals("frequency", "as_needed").holds(["frequency": "once_daily"]))
        #expect(!KindCondition.isNotEmpty("repeat").holds(["repeat": ""]))
        let meal = KindForms.defaults(for: .food, now: Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date())!)
        #expect(meal["mealType"] == "breakfast")
    }

    @Test func moneyAsChroniclesReadsIt() {
        #expect(QuickFinance.cents("15.99") == 1599)
        #expect(QuickFinance.cents("$1,250") == 125000)
        #expect(QuickFinance.cents(".5") == 50)
        #expect(QuickFinance.cents("12.345") == nil)
        #expect(QuickFinance.cents("abc") == nil)
    }

    @Test func billRecord() throws {
        let missingDate = QuickFinance.bill.record(["name": "Rent", "amount": "1450"], today: "2026-12-10")
        #expect(missingDate == .failure(QuickFinance.Problem("Pick a due date")))
        let bill = try QuickFinance.bill.record(["name": " Rent ", "amount": "1,450.00", "dueDate": "2027-01-01", "autopay": true, "categoryId": "c1"], today: "2026-12-10").get()
        #expect(bill == ["name": "Rent", "kind": "bill", "amountCents": .number(145000), "frequency": "monthly",
                         "dueDate": "2027-01-01", "status": "active", "categoryId": "c1", "autopay": true])
    }

    @Test func spendingRecord() throws {
        #expect((try? QuickFinance.spending.record(["description": "Gas", "amount": "0"], today: "2026-12-10").get()) == nil)
        let spent = try QuickFinance.spending.record(["description": "Groceries", "amount": "42.10"], today: "2026-12-10").get()
        #expect(spent == ["date": "2026-12-10", "description": "Groceries", "amountCents": .number(4210)])
    }

    @Test func categoriesInOrder() {
        let listed = QuickFinance.categories([
            (id: "b", record: ["name": "Groceries", "order": 2]), (id: "a", record: ["name": "Housing", "order": 0]),
            (id: "x", record: ["name": "Old", "order": 1, "archived": true]),
        ])
        #expect(listed.map(\.name) == ["Housing", "Groceries"])
    }

    @Test func routineTrainingMediaMenu() throws {
        #expect(KindForms.rows(for: .routine)?.map(\.label) == ["Activity", "Duration", "Days & times", "Exercises", "Notes"])
        #expect(KindForms.rows(for: .trainingPlan)?.map(\.label) == ["Template", "Active", "When", "Categories", "Phases", "Notes"])
        #expect(KindForms.rows(for: .media)?.map(\.label) == ["Type", "Details", "Shelf", "Progress", "Rating", "Tags", "Notes"])
        #expect(KindForms.shelves(for: "movie").map(\.label) == ["Watching", "Want to watch", "Watched", "Paused", "Didn’t finish"])
        #expect(KindForms.progressWord(45, type: "music") == "45% listened")

        let routine = try #require(EntryComposer.compose(EntryInput(topicID: 8, topicName: "Routines", text: "Morning stretch",
            kindFields: ["items": [["id": "i1", "name": "Pigeon pose", "amount": "2 min"]]]), fields: []))
        #expect(routine.metadata["_customFields"]?["routineName"] == "Morning stretch")
        #expect(routine.metadata["_customFields"]?["exerciseType"] == "yoga")
        #expect(routine.metadata["_customFields"]?["scheduleTimes"] == ["07:00"])

        let media = try #require(EntryComposer.compose(EntryInput(topicID: 9, topicName: "Media", text: "Dune",
            kindFields: ["creator": "Frank Herbert", "rating": .number(4.5), "tags": ["sci-fi"]]), fields: []))
        #expect(media.metadata["_customFields"]?["mediaTitle"] == "Dune")
        #expect(media.metadata["_customFields"]?["tags"] == ["sci-fi"])
        #expect(media.metadata["_customFields"]?["cover"] == .null)

        let menu = try #require(EntryComposer.compose(EntryInput(topicID: 10, topicName: "Menu plan",
            kindFields: ["weekStart": "2026-12-14", "days": ["2026-12-14": ["dinner": ["mealName": "Soup"]]]]), fields: []))
        #expect(menu.metadata["_customFields"]?["weekStart"] == "2026-12-14")
        #expect(menu.content.isEmpty)
    }

    // MARK: the last five forms

    private static let noon = ISO8601DateFormatter().date(from: "2026-12-12T20:00:00Z")!

    @Test func winsAreWrittenAsTheirTitleOverAList() throws {
        #expect(KindForms.rows(for: .wins)?.map(\.label) == ["Wins"])
        let wins: JSONValue = [["id": "w1", "text": "New glasses arrived"], ["id": "w2", "text": "  "], ["id": "w3", "text": "Returned the parcel"]]
        let input = EntryInput(topicID: 7, topicName: "Wins", kindFields: ["wins": wins])
        let composed = try #require(EntryComposer.compose(input, fields: [], now: Self.noon))
        let title = ChroniclesShapes.listTitle("Wins", day: Day.key(for: Self.noon))
        #expect(composed.content == "<p>\(title)</p><ul><li><p>New glasses arrived</p></li><li><p>Returned the parcel</p></li></ul>")
        #expect(composed.metadata["_customFields"]?["wins"]?.array?.count == 2, "an empty line isn't kept")
        // Edited later: the list keeps the title it has
        let edited = EntryInput(topicID: 7, topicName: "Wins", text: "Wins: 11/04/2026\nNew glasses arrived", kindFields: ["wins": [["id": "w1", "text": "New glasses arrived"]]])
        #expect(try #require(EntryComposer.compose(edited, fields: [], now: Self.noon)).content.hasPrefix("<p>Wins: 11/04/2026</p>"))
    }

    @Test func prioritiesGetTheDaysTitleAndKeepTheirTicks() throws {
        #expect(KindForms.rows(for: .priorities)?.map(\.label) == ["Priorities"])
        let input = EntryInput(topicID: 8, topicName: "Priorities", kindFields: ["priorities": [["id": "p1", "text": "Call the clinic", "done": true], ["id": "p2", "text": "Ship the deck"]]])
        let composed = try #require(EntryComposer.compose(input, fields: [], now: Self.noon))
        #expect(composed.content == "<p>\(ChroniclesShapes.listTitle("Priorities", day: Day.key(for: Self.noon)))</p>")
        let saved = PriorityList.items(from: composed.metadata["_customFields"]?["priorities"])
        #expect(saved.map(\.text) == ["Call the clinic", "Ship the deck"] && saved.map(\.done) == [true, false])
    }

    @Test func aShoppingListHasATitleItemsNotesAndRecipes() throws {
        #expect(!EntryKind.shoppingList.hidesText, "it has a title to write")
        let rows = try #require(KindForms.rows(for: .shoppingList, context: KindForms.Context(recipes: [RecipeRef(id: "41", name: "Lentil soup")])))
        #expect(rows.map(\.label) == ["Items", "Notes", "Recipes"])
        #expect(rows[2].controls.first?.control == .links(key: "linkedRecipeIds", options: [KindOption("41", "Lentil soup")],
                                                         addLabel: "Link a recipe", emptyText: "No recipes yet."))
        let items: JSONValue = [["id": "s1", "name": "Eggs", "category": "dairy", "checked": false]]
        let untitled = try #require(EntryComposer.compose(EntryInput(topicID: 12, topicName: "Shopping List", kindFields: ["items": items]), fields: [], now: Self.noon))
        #expect(untitled.content.hasPrefix("<p>Shopping list created on Dec "))
        #expect(untitled.metadata["_customFields"]?["notes"] == "" && untitled.metadata["_customFields"]?["linkedRecipeIds"] == [])
        let titled = try #require(EntryComposer.compose(EntryInput(topicID: 12, topicName: "Shopping List", text: "Weekend shop", kindFields: ["items": items]), fields: []))
        #expect(titled.content == "<p>Weekend shop</p>")
        #expect(KindForms.shoppingCategories.map(\.value).first == "produce" && KindForms.shoppingCategories.count == 10)
    }

    @Test func aRecipeHasItsDetailsIngredientsAndMethod() throws {
        #expect(KindForms.rows(for: .recipe)?.map(\.label) == ["Description", "Details", "Difficulty", "Ingredients", "Method", "Shopping lists"])
        let input = EntryInput(topicID: 9, topicName: "Recipes", text: "Lentil soup", kindFields: [
            "servings": "4", "ingredients": [["id": "i1", "amount": "2 cups", "name": "lentils"]], "steps": [["id": "t1", "title": "", "text": "Simmer."]]])
        let fields = try #require(EntryComposer.compose(input, fields: [])?.metadata["_customFields"])
        #expect(fields["recipeName"] == "Lentil soup" && fields["servings"] == "4" && fields["instructions"] == "" && fields["linkedShoppingListIds"] == [])
        // "2 cups rice" added is an amount and a name
        #expect(KindForms.splitIngredient("2 cups rice") == ("2 cups", "rice"))
        #expect(KindForms.splitIngredient("1/2 tsp salt") == ("1/2 tsp", "salt"))
        #expect(KindForms.splitIngredient("3 large eggs") == ("3 large", "eggs"))
        #expect(KindForms.splitIngredient("A pinch of salt") == ("", "A pinch of salt"))
    }

    @Test func aWellnessCheckInHasItsMoodCycleAndDay() throws {
        let labels = try #require(KindForms.rows(for: .wellness)?.map(\.label))
        #expect(labels == ["Water", "Sleep", "Mood", "Cycle", "Rested when you woke", "Woke in the night", "Did you dream?", "Ate today",
                           "Work day", "Social time", "Procrastinated", "Stress level", "Notes"])
        // The scale or a word beside it, one or the other
        #expect(KindForms.moodFields(4) == ["moodScore": 4, "moodWord": ""])
        #expect(KindForms.moodFields(7) == ["moodScore": 0, "moodWord": "stressed"])
        #expect(KindForms.mood(of: ["moodScore": 0, "moodWord": "sick"]) == 8 && KindForms.mood(of: ["moodScore": 3]) == 3 && KindForms.mood(of: [:]) == 0)
        // Edited from the journal: a flow logged makes it a period day; its own date stays
        let input = EntryInput(topicID: 3, topicName: "Wellness", kindFields: ["date": "2026-12-01", "flowIntensity": "light", "sleepHours": 7.5])
        let fields = try #require(EntryComposer.compose(input, fields: [], now: Self.noon)?.metadata["_customFields"])
        #expect(fields["periodToday"] == true && fields["date"] == "2026-12-01" && fields["waterGoal"] == 8)
        // Today's check-in, as the form opens with it
        var day = WellnessDay(entryID: "5", date: "2026-12-12")
        day.water = 3; day.mood = 4; day.wokeAtNight = false
        #expect(day.formFields == ["waterGlasses": 3, "moodScore": 4, "wokeAtNight": false])
    }
}

