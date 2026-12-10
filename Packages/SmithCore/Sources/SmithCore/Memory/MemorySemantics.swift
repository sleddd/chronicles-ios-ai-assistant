import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Closeness in meaning between a query and saved notes, from Apple's on-device sentence
/// embedding: nothing leaves the device and nothing is stored. A weak signal on its own, so
/// it only adds notes that are clearly closer than the rest; word matching still does most
/// of the work.
public enum MemorySemantics {
    /// The notes (by id) that are close in meaning to `query`: well below the typical distance
    /// of all of them, and close in absolute terms too. Empty when the embedding isn't available.
    public static func close(to query: String, among notes: [(id: UUID, text: String)], limit: Int = 8) -> [UUID] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.count >= 3, notes.count >= 2 else { return [] }
        let distances = notes.compactMap { note -> (UUID, Double)? in
            guard let noteDistance = distance(trimmedQuery, note.text) else { return nil }
            return (note.id, noteDistance)
        }
        guard distances.count >= 2 else { return [] }
        let sorted = distances.map(\.1).sorted()
        let median = sorted[sorted.count / 2]
        return distances.filter { $0.1 <= median - margin && $0.1 <= ceiling }
            .sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }

    // In cosine distance (1 − cos): related notes come out near 0.45–0.55, unrelated ones 0.75–0.9.
    /// How far below the median a note must be to count as close.
    static let margin = 0.15
    /// Never close past this, however far the rest are.
    static let ceiling = 0.6

    #if canImport(NaturalLanguage)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var embedding: NLEmbedding?? = .none
    /// Each text's vector, worked out once (kept in memory only, never written anywhere).
    nonisolated(unsafe) private static var vectors: [String: [Double]] = [:]

    static func vector(_ text: String) -> [Double]? {
        let clippedText = String(text.prefix(500))
        if let cachedVector = vectors[clippedText] { return cachedVector }
        if case .none = embedding { embedding = .some(NLEmbedding.sentenceEmbedding(for: .english)) }
        guard case .some(let sentenceEmbedding?) = embedding, let textVector = sentenceEmbedding.vector(for: clippedText) else { return nil }
        if vectors.count > 5000 { vectors.removeAll() }
        vectors[clippedText] = textVector
        return textVector
    }

    /// Cosine distance, 1 − cos: 0 for the same meaning. (NLEmbedding's own `distance` is √(2·this).)
    static func distance(_ firstText: String, _ secondText: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let firstVector = vector(firstText), let secondVector = vector(secondText), firstVector.count == secondVector.count else { return nil }
        var dot = 0.0, firstNormSquared = 0.0, secondNormSquared = 0.0
        for dimension in firstVector.indices { dot += firstVector[dimension] * secondVector[dimension]; firstNormSquared += firstVector[dimension] * firstVector[dimension]; secondNormSquared += secondVector[dimension] * secondVector[dimension] }
        guard firstNormSquared > 0, secondNormSquared > 0 else { return nil }
        let cosineDistance = 1 - dot / (firstNormSquared.squareRoot() * secondNormSquared.squareRoot())
        return cosineDistance.isFinite ? cosineDistance : nil
    }
    #else
    static func distance(_ firstText: String, _ secondText: String) -> Double? { nil }
    #endif
}
