import Foundation

// Changing what is already in their Chronicles collections (the Media journal) and adding
// to the kitchen ones (Recipes, Shopping List). Shapes as Chronicles' own forms save them
// (client/src/utils/media.ts, types/fields.ts RecipeFieldValues, ShoppingListFieldValues).

/// Moves something in their Media journal to another shelf, or records how far through it they
/// are, their rating, or a few words of theirs about it. Saved at once, with Undo.
public struct UpdateMediaTool: LocalTool {
    let context: ChroniclesActionContext
    let userMessage: String
    public init(_ context: ChroniclesActionContext, userMessage: String) {
        self.context = context
        self.userMessage = userMessage
    }
    public var changesData: Bool { true }
    public var name: String { "update_media" }
    public var description: String {
        "Changes a book, movie, TV show or music already in their Media journal: its shelf, how far through it they are, "
            + "their rating, the season they're on, or a few words of theirs about it. Saved at once, with an Undo chip on screen "
            + "for 2 minutes. Use when they ask to change the named title in their Media journal, or say yes to your offer to. "
            + "Set the fields they asked to change. Something not in "
            + "the journal yet is added with add_media."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "title": ["type": "string", "description": "Words from its title"],
            "media_id": ["type": "string", "description": "Its id from find_media, when the title matches more than one"],
            "type": ["type": "string", "enum": ["book", "movie", "tv", "music"]],
            "shelf": ["type": "string", "enum": ["current", "want", "done", "paused", "dnf"],
                      "description": "current: reading / watching / listening now; want: want to; done: finished; dnf: didn't finish"],
            "progress": ["type": "integer", "description": "How far through, 0 to 100 percent"],
            "rating": ["type": "number", "description": "Their own rating, 0.5 to 5 in halves. Only if they gave one."],
            "season": ["type": "string", "description": "TV: the season they're on, like \"Season 2\""],
            "add_notes": ["type": "string", "description": "Their own words about it, added after any notes already there"],
        ], "additionalProperties": false]
    }

    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        var pool = snapshot.media ?? []
        if let type = input["type"]?.string, ["book", "movie", "tv", "music"].contains(type) { pool = pool.filter { $0.type == type } }
        let item: MediaItem
        if let wanted = input["media_id"]?.string ?? input["media_id"]?.int.map(String.init), !wanted.isEmpty {
            guard let found = pool.first(where: { $0.id == wanted }) else { return "Nothing in their Media journal has that id." }
            item = found
        } else {
            let query = input["title"]?.string ?? ""
            let (match, candidates) = bestMatch(pool, name: \.title, query: query)
            guard let match else {
                return candidates.isEmpty ? "Nothing in their Media journal matches \"\(query)\"; add_media adds it."
                    : "Which one? \(candidates.joined(separator: ", ")). (find_media gives each one's id.)"
            }
            item = match
        }

        guard ChroniclesWriteRequest.allowsMediaUpdate(title: item.title, in: userMessage) else {
            return "Not changed. This needs their direct request to update the named title in Media. Continue the conversation."
        }
        var changes: [String: JSONValue] = [:]
        var said: [String] = []
        let shelf = input["shelf"]?.string.flatMap { ["current", "want", "done", "paused", "dnf"].contains($0) ? $0 : nil }
        if let shelf {
            changes["shelf"] = .string(shelf)
            var moved = item; moved.shelf = shelf
            said.append("on \(moved.shelfLabel)")
        }
        if let givenProgress = input["progress"]?.int {
            let percent = max(0, min(100, givenProgress)); changes["progress"] = .number(Double(percent)); said.append("\(percent)% through")
        } else if shelf == "done", item.progress < 100 {
            changes["progress"] = 100
        }
        if let givenRating = input["rating"]?.double {
            let rating = (max(0.5, min(5, givenRating)) * 2).rounded() / 2; changes["rating"] = .number(rating); said.append("rated \(rating.formatted())")
        }
        if let season = input["season"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !season.isEmpty {
            changes["season"] = .string(String(season.prefix(60))); said.append(String(season.prefix(60)))
        }
        let addNotes = input["add_notes"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !addNotes.isEmpty {
            let joined = item.notes.isEmpty ? addNotes : item.notes + "\n" + addNotes
            changes["notes"] = .string(String(joined.prefix(2000))); said.append("a note added")
        }
        guard !changes.isEmpty else { return "Nothing to change on \"\(item.title)\"." }

        guard let writer = await context.writer(), let id = Int(item.id) else { return "Smith is locked; unlock first." }
        if let topic = await context.topicID(["Media", "Media journal", "Media library"]), await context.isKeptFromAI(topic: topic) {
            return "They keep their Media journal from AI, so you can't change it. They can do it in Chronicles."
        }
        let before = try await writer.updateEntry(id: id) { _, metadata in
            var customFields = metadata["_customFields"]?.object ?? [:]
            for (field, value) in changes { customFields[field] = value }
            metadata["_customFields"] = .object(customFields)
        }
        // Undo puts back just these fields, leaving anything else changed on it since
        let fieldsBefore = before.metadata["_customFields"]?.object ?? [:]
        let writeResult = WriteResult(summary: "\"\(item.title)\": \(said.isEmpty ? "updated" : said.joined(separator: ", ")).",
                            undo: .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: changes.keys.map { ($0, fieldsBefore[$0]) })))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

/// What a recipe tool reads from its input: each field only when it was given.
struct RecipeInput {
    var fields: [String: JSONValue] = [:]
    var said: [String] = []

    static let categories = ["breakfast", "lunch", "dinner", "snack", "dessert"]
    static let difficulties = ["easy", "medium", "hard"]
    static let maxIngredients = 60
    static let maxSteps = 40

    init(_ input: JSONValue) {
        func line(_ key: String, _ max: Int) -> String? {
            input[key]?.string.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max)) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        /// Whole minutes or servings, as Chronicles keeps them (a number in a string).
        func whole(_ key: String, _ max: Int) -> String? {
            (input[key]?.int ?? input[key]?.string.flatMap { Int($0) }).flatMap { $0 > 0 && $0 <= max ? String($0) : nil }
        }
        if let description = line("description", 200) { fields["description"] = .string(description) }
        if let category = input["category"]?.string, Self.categories.contains(category) { fields["category"] = .string(category) }
        if let cuisine = line("cuisine", 40) { fields["cuisine"] = .string(cuisine) }
        if let servings = whole("servings", 50) { fields["servings"] = .string(servings) }
        if let prepMinutes = whole("prep_minutes", 24 * 60) { fields["prepTime"] = .string(prepMinutes) }
        if let cookMinutes = whole("cook_minutes", 24 * 60) { fields["cookTime"] = .string(cookMinutes) }
        if let difficulty = input["difficulty"]?.string, Self.difficulties.contains(difficulty) { fields["difficulty"] = .string(difficulty) }
        if let list = input["ingredients"]?.array { fields["ingredients"] = .array(Self.ingredients(list)) }
        if let list = input["steps"]?.array {
            fields["steps"] = .array(list.prefix(Self.maxSteps).compactMap { step -> JSONValue? in
                let text = String((step.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
                return text.isEmpty ? nil : ["id": .string(UUID().uuidString.lowercased()), "title": "", "text": .string(text)]
            })
        }
    }

    static func ingredients(_ list: [JSONValue]) -> [JSONValue] {
        list.prefix(maxIngredients).compactMap { ingredient -> JSONValue? in
            let name = String((ingredient["name"]?.string ?? ingredient.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            guard !name.isEmpty else { return nil }
            let amount = String((ingredient["amount"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            return ["id": .string(UUID().uuidString.lowercased()), "amount": .string(amount), "name": .string(name)]
        }
    }

    static let schema: [String: JSONValue] = [
        "description": ["type": "string", "description": "One short line about it"],
        "category": ["type": "string", "enum": ["breakfast", "lunch", "dinner", "snack", "dessert"]],
        "cuisine": ["type": "string"],
        "servings": ["type": "integer"],
        "prep_minutes": ["type": "integer"],
        "cook_minutes": ["type": "integer"],
        "difficulty": ["type": "string", "enum": ["easy", "medium", "hard"]],
        "ingredients": ["type": "array", "items": ["type": "object", "properties": [
            "amount": ["type": "string", "description": "e.g. \"2 cups\"; empty when there's none"],
            "name": ["type": "string"],
        ], "required": ["name"], "additionalProperties": false]],
        "steps": ["type": "array", "items": ["type": "string"], "description": "The method, one step each, in order"],
    ]
}

extension ChroniclesShapes {
    /// A Recipe entry as Chronicles' recipe form saves it: the name as the entry's text, the rest in its fields.
    static func recipe(name: String, fields: [String: JSONValue], topicID: Int) -> (content: String, metadata: JSONValue) {
        let recipeName = String(name.prefix(200))
        var customFields: [String: JSONValue] = [
            "recipeName": .string(recipeName), "description": "", "category": "", "servings": "", "prepTime": "", "cookTime": "",
            "difficulty": "", "cuisine": "", "ingredients": [], "steps": [], "instructions": "", "linkedShoppingListIds": [],
        ]
        for (field, value) in fields { customFields[field] = value }
        return (html(recipeName), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    /// "Shopping list created on Dec 6, 2026", Chronicles' name for a list saved without a title.
    static func shoppingListTitle(_ now: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone; formatter.dateFormat = "MMM d, yyyy"
        return "Shopping list created on \(formatter.string(from: now))"
    }
}

/// Saves a recipe to their Recipes in Chronicles.
public struct AddRecipeTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "add_recipe" }
    public var description: String {
        "Saves a recipe to their Recipes in Chronicles: its name, ingredients and method, and the rest when known. "
            + "Ingredients and steps as they gave them, or as you wrote them together."
    }
    public var inputSchema: JSONValue {
        var props = RecipeInput.schema
        props["name"] = ["type": "string"]
        props["explicit"] = explicitProperty
        return ["type": "object", "properties": .object(props), "required": ["name", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let name = input["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return "No recipe name given." }
        if let existing = await context.snapshot()?.recipes?.first(where: { EntryTags.same($0.name, name) }) {
            return "\"\(existing.name)\" is already in their Recipes. Nothing was added; update_recipe changes it."
        }
        let parsed = RecipeInput(input)
        guard input["explicit"]?.bool == true else { return askFirst("save the recipe \"\(name)\"") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID(["Recipe", "Recipes"]) else {
            return "There's no Recipe topic in their Chronicles yet. They can open Recipes in Chronicles once to make it."
        }
        if await context.isKeptFromAI(topic: topic) { return "They keep Recipes from AI, so you can't add one. They can add it in Chronicles." }
        let shape = ChroniclesShapes.recipe(name: name, fields: parsed.fields, topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: context.now())
        let count = parsed.fields["ingredients"]?.array?.count ?? 0
        let writeResult = WriteResult(summary: "Saved the recipe \"\(name)\"\(count > 0 ? " (\(count) ingredients)" : "").", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

/// Changes one of their recipes: its details, its ingredients (all of them, or some added) or its method.
public struct UpdateRecipeTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "update_recipe" }
    public var description: String {
        "Changes one of their recipes in Chronicles. Only the fields given change. ingredients and steps replace the whole "
            + "list; add_ingredients adds to the ingredients already there."
    }
    public var inputSchema: JSONValue {
        var props = RecipeInput.schema
        props["recipe"] = ["type": "string", "description": "Words from the recipe's name"]
        props["new_name"] = ["type": "string"]
        props["add_ingredients"] = RecipeInput.schema["ingredients"]
        props["explicit"] = explicitProperty
        return ["type": "object", "properties": .object(props), "required": ["recipe", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let query = input["recipe"]?.string ?? ""
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (match, candidates) = bestMatch(snapshot.recipes ?? [], name: \.name, query: query)
        guard let recipe = match, let id = Int(recipe.id) else {
            return candidates.isEmpty ? "None of their recipes matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        let parsed = RecipeInput(input)
        let adding = RecipeInput.ingredients(input["add_ingredients"]?.array ?? [])
        let newName = input["new_name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).description ?? ""
        guard !parsed.fields.isEmpty || !adding.isEmpty || !newName.isEmpty else { return "Nothing to change on \"\(recipe.name)\"." }
        guard input["explicit"]?.bool == true else { return askFirst("change the recipe \"\(recipe.name)\"") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        if let topic = await context.topicID(["Recipe", "Recipes"]), await context.isKeptFromAI(topic: topic) {
            return "They keep Recipes from AI, so you can't change one. They can do it in Chronicles."
        }
        let before = try await writer.updateEntry(id: id) { content, metadata in
            var customFields = metadata["_customFields"]?.object ?? [:]
            for (field, value) in parsed.fields { customFields[field] = value }
            if !adding.isEmpty { customFields["ingredients"] = .array((customFields["ingredients"]?.array ?? []) + adding) }
            if !newName.isEmpty { customFields["recipeName"] = .string(newName); content = ChroniclesShapes.html(newName) }
            metadata["_customFields"] = .object(customFields)
        }
        let writeResult = WriteResult(summary: "Updated the recipe \"\(newName.isEmpty ? recipe.name : newName)\".",
                            undo: .restoreEntry(id: id, content: before.content, metadata: before.metadata))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

/// Puts things on their shopping list: the newest one still open, or a new one.
public struct AddToShoppingListTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "add_to_shopping_list" }
    static let categories = ["produce", "meat", "dairy", "bakery", "frozen", "beverages", "sundries", "personal_care", "household", "other"]
    public var description: String {
        "Adds items to their shopping list in Chronicles: the newest list with something still to get, or a new list when "
            + "they have none open or ask for a new one. Something already on the list and not yet bought isn't added twice."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "items": ["type": "array", "items": ["type": "object", "properties": [
                "name": ["type": "string"],
                "category": ["type": "string", "enum": .array(Self.categories.map { .string($0) })],
            ], "required": ["name"], "additionalProperties": false]],
            "new_list": ["type": "boolean", "description": "Start a new list rather than adding to the open one"],
            "explicit": explicitProperty,
        ], "required": ["items", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let asked = (input["items"]?.array ?? []).prefix(60).compactMap { askedItem -> (name: String, category: String)? in
            let itemName = String((askedItem["name"]?.string ?? askedItem.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            guard !itemName.isEmpty else { return nil }
            let category = askedItem["category"]?.string.flatMap { Self.categories.contains($0) ? $0 : nil } ?? "other"
            return (itemName, category)
        }
        guard !asked.isEmpty else { return "No items given." }
        let names = asked.map(\.name).joined(separator: ", ")
        guard input["explicit"]?.bool == true else { return askFirst("add \(names) to the shopping list") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID(["Shopping List", "Shopping Lists"]) else {
            return "There's no Shopping List topic in their Chronicles yet. They can open Shopping in Chronicles once to make it."
        }
        if await context.isKeptFromAI(topic: topic) { return "They keep shopping lists from AI, so you can't add to one. They can do it in Chronicles." }
        func item(_ wanted: (name: String, category: String)) -> JSONValue {
            ["id": .string(UUID().uuidString.lowercased()), "name": .string(wanted.name), "category": .string(wanted.category), "checked": false]
        }
        let open = input["new_list"]?.bool == true ? nil : await context.snapshot()?.shoppingLists?.first
        guard let open, let id = Int(open.entryID) else {
            let title = ChroniclesShapes.shoppingListTitle(context.now(), timeZone: context.timeZone)
            let customFields: [String: JSONValue] = ["items": .array(asked.map(item)), "notes": "", "linkedRecipeIds": []]
            let id = try await writer.createEntry(content: ChroniclesShapes.html(title),
                                                  metadata: ["_taxonomyId": .number(Double(topic)), "_customFields": .object(customFields)], now: context.now())
            let writeResult = WriteResult(summary: "Started a new shopping list with \(names).", undo: .deleteEntry(id: id))
            await context.didWrite(writeResult)
            return writeResult.summary
        }
        var added: [String] = []
        var already: [String] = []
        let before = try await writer.updateEntry(id: id) { _, metadata in
            var customFields = metadata["_customFields"]?.object ?? [:]
            var items = customFields["items"]?.array ?? []
            // Read from the list as it is now, not as Smith last saw it
            let toGet = Set(items.filter { $0["checked"]?.bool != true }.compactMap { $0["name"]?.string?.lowercased() })
            for wanted in asked {
                if toGet.contains(wanted.name.lowercased()) || added.contains(where: { $0.lowercased() == wanted.name.lowercased() }) {
                    already.append(wanted.name)
                } else {
                    items.append(item(wanted)); added.append(wanted.name)
                }
            }
            customFields["items"] = .array(items)
            metadata["_customFields"] = .object(customFields)
        }
        if added.isEmpty { return "Already on \(open.title): \(already.joined(separator: ", ")). Nothing was added." }
        let also = already.isEmpty ? "" : " (already there: \(already.joined(separator: ", ")))"
        let writeResult = WriteResult(summary: "Added \(added.joined(separator: ", ")) to \(open.title)\(also).",
                            undo: .restoreFields(id: id, fields: ["items": before.metadata["_customFields"]?["items"]]))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}
