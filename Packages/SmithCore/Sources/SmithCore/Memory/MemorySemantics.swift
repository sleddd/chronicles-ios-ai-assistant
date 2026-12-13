import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Closeness in meaning between a query and saved notes, from Apple's on-device embedding
/// (`OnDeviceEmbedder`): nothing leaves the device and nothing is stored. A weak signal on its own,
/// so it only adds notes that stand clearly above the rest; word matching still does most of the work.
public enum MemorySemantics {
    /// The notes (by id) close in meaning to `query`: clearly more alike than the typical note, so
    /// it works the same whichever model made the vectors. Empty when the embedding isn't available.
    public static func close(to query: String, among notes: [(id: UUID, text: String)], limit: Int = 8,
                             embedder: TextEmbedder = OnDeviceEmbedder.shared) -> [UUID] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.count >= 3, notes.count >= minimumNotes, let queryVector = embedder.vector(trimmedQuery) else { return [] }
        let noteVectors = notes.compactMap { note in embedder.vector(note.text).map { vector in (note.id, vector) } }
        // Measured from what the notes share (their mean taken away), so what sets one apart counts
        let center = RecallIndex.mean(noteVectors.map(\.1))
        let centeredQuery = RecallIndex.subtracting(center, from: queryVector)
        let similarities = noteVectors.map { entry in (entry.0, RecallIndex.cosine(centeredQuery, RecallIndex.subtracting(center, from: entry.1))) }
        guard similarities.count >= minimumNotes else { return [] }
        let mean = similarities.map(\.1).reduce(0, +) / Double(similarities.count)
        let deviation = (similarities.map { entry in (entry.1 - mean) * (entry.1 - mean) }.reduce(0, +) / Double(similarities.count)).squareRoot()
        guard deviation > 0, let best = similarities.map(\.1).max() else { return [] }
        // Well above the typical note, and in the upper half of the way to the best one
        return similarities.filter { entry in entry.1 >= mean + standOut * deviation && entry.1 >= mean + (best - mean) / 2 }
            .sorted { first, second in first.1 > second.1 }.prefix(limit).map(\.0)
    }

    /// Fewer notes than this can't show what is typical.
    static let minimumNotes = 4
    /// How many deviations above the typical similarity a note must be.
    static let standOut = 2.0
}
