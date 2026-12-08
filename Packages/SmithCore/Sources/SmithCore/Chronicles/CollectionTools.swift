import Foundation

// Changing what is already in their Chronicles collections (the Media journal) and adding
// to the kitchen ones (Recipes, Shopping List). Shapes as Chronicles' own forms save them
// (client/src/utils/media.ts, types/fields.ts RecipeFieldValues, ShoppingListFieldValues).

/// Moves something in their Media journal to another shelf, or records how far through it they
/// are, their rating, or a few words of theirs about it. Saved at once, with Undo.
public struct UpdateMediaTool: LocalTool {
    let ctx: ChroniclesActionContext
    let userMessage: String
    public init(_ ctx: ChroniclesActionContext, userMessage: String) {
        self.ctx = ctx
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
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        var pool = snap.media ?? []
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
        var set: [String: JSONValue] = [:]
        var said: [String] = []
        let shelf = input["shelf"]?.string.flatMap { ["current", "want", "done", "paused", "dnf"].contains($0) ? $0 : nil }
        if let shelf {
            set["shelf"] = .string(shelf)
            var moved = item; moved.shelf = shelf
            said.append("on \(moved.shelfLabel)")
        }
        if let p = input["progress"]?.int {
            let v = max(0, min(100, p)); set["progress"] = .number(Double(v)); said.append("\(v)% through")
        } else if shelf == "done", item.progress < 100 {
            set["progress"] = 100
        }
        if let r = input["rating"]?.double {
            let v = (max(0.5, min(5, r)) * 2).rounded() / 2; set["rating"] = .number(v); said.append("rated \(v.formatted())")
        }
        if let season = input["season"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !season.isEmpty {
            set["season"] = .string(String(season.prefix(60))); said.append(String(season.prefix(60)))
        }
        let addNotes = input["add_notes"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !addNotes.isEmpty {
            let joined = item.notes.isEmpty ? addNotes : item.notes + "\n" + addNotes
            set["notes"] = .string(String(joined.prefix(2000))); said.append("a note added")
        }
        guard !set.isEmpty else { return "Nothing to change on \"\(item.title)\"." }

        guard let writer = await ctx.writer(), let id = Int(item.id) else { return "Smith is locked; unlock first." }
        if let topic = await ctx.topicID(["Media", "Media journal", "Media library"]), await ctx.isKeptFromAI(topic: topic) {
            return "They keep their Media journal from AI, so you can't change it. They can do it in Chronicles."
        }
        let before = try await writer.updateEntry(id: id) { _, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            for (k, v) in set { cf[k] = v }
            meta["_customFields"] = .object(cf)
        }
        // Undo puts back just these fields, leaving anything else changed on it since
        let was = before.metadata["_customFields"]?.object ?? [:]
        let r = WriteResult(summary: "\"\(item.title)\": \(said.isEmpty ? "updated" : said.joined(separator: ", ")).",
                            undo: .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: set.keys.map { ($0, was[$0]) })))
        await ctx.didWrite(r)
        return r.summary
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
        func line(_ k: String, _ max: Int) -> String? {
            input[k]?.string.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max)) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        /// Whole minutes or servings, as Chronicles keeps them (a number in a string).
        func whole(_ k: String, _ max: Int) -> String? {
            (input[k]?.int ?? input[k]?.string.flatMap { Int($0) }).flatMap { $0 > 0 && $0 <= max ? String($0) : nil }
        }
        if let v = line("description", 200) { fields["description"] = .string(v) }
        if let v = input["category"]?.string, Self.categories.contains(v) { fields["category"] = .string(v) }
        if let v = line("cuisine", 40) { fields["cuisine"] = .string(v) }
        if let v = whole("servings", 50) { fields["servings"] = .string(v) }
        if let v = whole("prep_minutes", 24 * 60) { fields["prepTime"] = .string(v) }
        if let v = whole("cook_minutes", 24 * 60) { fields["cookTime"] = .string(v) }
        if let v = input["difficulty"]?.string, Self.difficulties.contains(v) { fields["difficulty"] = .string(v) }
        if let list = input["ingredients"]?.array { fields["ingredients"] = .array(Self.ingredients(list)) }
        if let list = input["steps"]?.array {
            fields["steps"] = .array(list.prefix(Self.maxSteps).compactMap { s -> JSONValue? in
                let text = String((s.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
                return text.isEmpty ? nil : ["id": .string(UUID().uuidString.lowercased()), "title": "", "text": .string(text)]
            })
        }
    }

    static func ingredients(_ list: [JSONValue]) -> [JSONValue] {
        list.prefix(maxIngredients).compactMap { i -> JSONValue? in
            let name = String((i["name"]?.string ?? i.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            guard !name.isEmpty else { return nil }
            let amount = String((i["amount"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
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
        let n = String(name.prefix(200))
        var cf: [String: JSONValue] = [
            "recipeName": .string(n), "description": "", "category": "", "servings": "", "prepTime": "", "cookTime": "",
            "difficulty": "", "cuisine": "", "ingredients": [], "steps": [], "instructions": "", "linkedShoppingListIds": [],
        ]
        for (k, v) in fields { cf[k] = v }
        return (html(n), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(cf)])
    }

    /// "Shopping list created on Dec 6, 2026", Chronicles' name for a list saved without a title.
    static func shoppingListTitle(_ now: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "MMM d, yyyy"
        return "Shopping list created on \(f.string(from: now))"
    }
}

/// Saves a recipe to their Recipes in Chronicles.
public struct AddRecipeTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        if let have = await ctx.snapshot()?.recipes?.first(where: { EntryTags.same($0.name, name) }) {
            return "\"\(have.name)\" is already in their Recipes. Nothing was added; update_recipe changes it."
        }
        let parsed = RecipeInput(input)
        guard input["explicit"]?.bool == true else { return askFirst("save the recipe \"\(name)\"") }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID(["Recipe", "Recipes"]) else {
            return "There's no Recipe topic in their Chronicles yet. They can open Recipes in Chronicles once to make it."
        }
        if await ctx.isKeptFromAI(topic: topic) { return "They keep Recipes from AI, so you can't add one. They can add it in Chronicles." }
        let shape = ChroniclesShapes.recipe(name: name, fields: parsed.fields, topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: ctx.now())
        let count = parsed.fields["ingredients"]?.array?.count ?? 0
        let r = WriteResult(summary: "Saved the recipe \"\(name)\"\(count > 0 ? " (\(count) ingredients)" : "").", undo: .deleteEntry(id: id))
        await ctx.didWrite(r)
        return r.summary
    }
}

/// Changes one of their recipes: its details, its ingredients (all of them, or some added) or its method.
public struct UpdateRecipeTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        let (match, candidates) = bestMatch(snap.recipes ?? [], name: \.name, query: query)
        guard let recipe = match, let id = Int(recipe.id) else {
            return candidates.isEmpty ? "None of their recipes matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        let parsed = RecipeInput(input)
        let adding = RecipeInput.ingredients(input["add_ingredients"]?.array ?? [])
        let newName = input["new_name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).description ?? ""
        guard !parsed.fields.isEmpty || !adding.isEmpty || !newName.isEmpty else { return "Nothing to change on \"\(recipe.name)\"." }
        guard input["explicit"]?.bool == true else { return askFirst("change the recipe \"\(recipe.name)\"") }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        if let topic = await ctx.topicID(["Recipe", "Recipes"]), await ctx.isKeptFromAI(topic: topic) {
            return "They keep Recipes from AI, so you can't change one. They can do it in Chronicles."
        }
        let before = try await writer.updateEntry(id: id) { content, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            for (k, v) in parsed.fields { cf[k] = v }
            if !adding.isEmpty { cf["ingredients"] = .array((cf["ingredients"]?.array ?? []) + adding) }
            if !newName.isEmpty { cf["recipeName"] = .string(newName); content = ChroniclesShapes.html(newName) }
            meta["_customFields"] = .object(cf)
        }
        let r = WriteResult(summary: "Updated the recipe \"\(newName.isEmpty ? recipe.name : newName)\".",
                            undo: .restoreEntry(id: id, content: before.content, metadata: before.metadata))
        await ctx.didWrite(r)
        return r.summary
    }
}

/// Puts things on their shopping list: the newest one still open, or a new one.
public struct AddToShoppingListTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        let asked = (input["items"]?.array ?? []).prefix(60).compactMap { i -> (name: String, category: String)? in
            let n = String((i["name"]?.string ?? i.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            guard !n.isEmpty else { return nil }
            let c = i["category"]?.string.flatMap { Self.categories.contains($0) ? $0 : nil } ?? "other"
            return (n, c)
        }
        guard !asked.isEmpty else { return "No items given." }
        let names = asked.map(\.name).joined(separator: ", ")
        guard input["explicit"]?.bool == true else { return askFirst("add \(names) to the shopping list") }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID(["Shopping List", "Shopping Lists"]) else {
            return "There's no Shopping List topic in their Chronicles yet. They can open Shopping in Chronicles once to make it."
        }
        if await ctx.isKeptFromAI(topic: topic) { return "They keep shopping lists from AI, so you can't add to one. They can do it in Chronicles." }
        func item(_ a: (name: String, category: String)) -> JSONValue {
            ["id": .string(UUID().uuidString.lowercased()), "name": .string(a.name), "category": .string(a.category), "checked": false]
        }
        let open = input["new_list"]?.bool == true ? nil : await ctx.snapshot()?.shoppingLists?.first
        guard let open, let id = Int(open.entryID) else {
            let title = ChroniclesShapes.shoppingListTitle(ctx.now(), timeZone: ctx.timeZone)
            let cf: [String: JSONValue] = ["items": .array(asked.map(item)), "notes": "", "linkedRecipeIds": []]
            let id = try await writer.createEntry(content: ChroniclesShapes.html(title),
                                                  metadata: ["_taxonomyId": .number(Double(topic)), "_customFields": .object(cf)], now: ctx.now())
            let r = WriteResult(summary: "Started a new shopping list with \(names).", undo: .deleteEntry(id: id))
            await ctx.didWrite(r)
            return r.summary
        }
        var added: [String] = []
        var already: [String] = []
        let before = try await writer.updateEntry(id: id) { _, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            var items = cf["items"]?.array ?? []
            // Read from the list as it is now, not as Smith last saw it
            let toGet = Set(items.filter { $0["checked"]?.bool != true }.compactMap { $0["name"]?.string?.lowercased() })
            for a in asked {
                if toGet.contains(a.name.lowercased()) || added.contains(where: { $0.lowercased() == a.name.lowercased() }) {
                    already.append(a.name)
                } else {
                    items.append(item(a)); added.append(a.name)
                }
            }
            cf["items"] = .array(items)
            meta["_customFields"] = .object(cf)
        }
        if added.isEmpty { return "Already on \(open.title): \(already.joined(separator: ", ")). Nothing was added." }
        let also = already.isEmpty ? "" : " (already there: \(already.joined(separator: ", ")))"
        let r = WriteResult(summary: "Added \(added.joined(separator: ", ")) to \(open.title)\(also).",
                            undo: .restoreFields(id: id, fields: ["items": before.metadata["_customFields"]?["items"]]))
        await ctx.didWrite(r)
        return r.summary
    }
}
