import Foundation
import SmithCore

/// Imports a Chronicles Export All file into Smith's database (plan, section 1).
/// The whole import happens in memory first and is saved in one go, so a bad
/// file changes nothing.
@MainActor
enum Importer {
    struct Receipt: Equatable {
        var added = 0, updated = 0, removed = 0, newJournal = 0
        var exportedAt: Date

        var text: String {
            var bits = ["+\(added) added", "\(updated) updated", "\(removed) removed"]
            if newJournal > 0 { bits.append("\(newJournal) new journal \(newJournal == 1 ? "entry" : "entries") summarized") }
            return bits.joined(separator: " · ")
        }
    }

    enum ImportError: LocalizedError {
        case older(Date)
        case tooLarge
        var errorDescription: String? {
            switch self {
            case .older(let d):
                "This export (\(d.formatted(date: .abbreviated, time: .shortened))) is older than the data Smith already has."
            case .tooLarge:
                "That file is too large to be a Chronicles export."
            }
        }
    }

    /// Reads and imports a file the person picked or shared.
    static func importFile(_ url: URL, into store: SmithStore, allowOlder: Bool = false) async throws -> Receipt {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Read and parsed off the main thread; a file far larger than any export is refused unread
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxFileSize else { throw ImportError.tooLarge }
        let data = try await Task.detached { try Data(contentsOf: url) }.value
        return try await importData(data, into: store, allowOlder: allowOlder)
    }

    static let maxFileSize = 200 * 1024 * 1024

    static func importData(_ data: Data, into store: SmithStore, allowOlder: Bool = false) async throws -> Receipt {
        var parsed = try await Task.detached { try ExportParser.parse(data) }.value
        if let current = store.snapshot?.exportedAt, parsed.snapshot.exportedAt < current, !allowOlder {
            throw ImportError.older(parsed.snapshot.exportedAt)
        }
        let existing = Dictionary(store.journal.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let records = await JournalVaultBuilder.records(for: parsed.journal, existing: existing,
                                                        neverMention: store.settings.neverMentionTopics,
                                                        summarizer: OnDeviceJournalSummarizer())
        // Drop the entry text now that it's been summarized.
        parsed.journal = []

        var receipt = Receipt(exportedAt: parsed.snapshot.exportedAt)
        let old = store.snapshot
        func diff<T: Identifiable & Equatable>(_ a: [T]?, _ b: [T]) where T.ID == String {
            let before = Dictionary((a ?? []).map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
            let after = Set(b.map(\.id))
            for item in b {
                if let o = before[item.id] { if o != item { receipt.updated += 1 } } else { receipt.added += 1 }
            }
            receipt.removed += before.keys.filter { !after.contains($0) }.count
        }
        let s = parsed.snapshot
        diff(old?.tasks, s.tasks); diff(old?.goals, s.goals); diff(old?.milestones, s.milestones)
        diff(old?.calendar, s.calendar); diff(old?.habits, s.habits); diff(old?.medications, s.medications)
        diff(old?.bills, s.bills)
        receipt.newJournal = records.filter { existing[$0.id] == nil }.count

        store.replaceChronicles(s, journal: records)
        return receipt
    }

}
