import Foundation
import SmithCore

/// What was half-written when Smith locked: the message box, the quick entry, and what was
/// typed on the Letters, Reminders and Today pages. At the lock it is sealed in the vault
/// (a personal file, opened only with the Chronicles key) and leaves memory; at the next
/// unlock it comes back where it was, and the file goes.
struct LockedDrafts: Codable, Equatable {
    static let file = "drafts.smith"

    var messageBox = ""
    var entryText = ""
    var entryTags: [String] = []
    var entryTopicID: Int?
    var entryFieldValues: [String: JSONValue] = [:]
    var entryKindFields: [String: JSONValue] = [:]
    var pages = PageDrafts()

    init(messageBox: String, entry: EntryDraft, pages: PageDrafts) {
        self.messageBox = messageBox
        entryText = entry.text
        entryTags = entry.tags
        entryTopicID = entry.topicID
        entryFieldValues = entry.fieldValues
        entryKindFields = entry.kindFields
        self.pages = pages
    }

    var entry: EntryDraft {
        EntryDraft(text: entryText, tags: entryTags, topicID: entryTopicID, fieldValues: entryFieldValues, kindFields: entryKindFields)
    }

    /// Nothing was being written.
    var isEmpty: Bool {
        messageBox.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && entry == EntryDraft() && pages == PageDrafts()
    }
}
