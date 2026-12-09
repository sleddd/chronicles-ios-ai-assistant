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
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3, notes.count >= 2 else { return [] }
        let distances = notes.compactMap { n -> (UUID, Double)? in
            guard let d = distance(q, n.text) else { return nil }
            return (n.id, d)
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
        let t = String(text.prefix(500))
        if let v = vectors[t] { return v }
        if case .none = embedding { embedding = .some(NLEmbedding.sentenceEmbedding(for: .english)) }
        guard case .some(let e?) = embedding, let v = e.vector(for: t) else { return nil }
        if vectors.count > 5000 { vectors.removeAll() }
        vectors[t] = v
        return v
    }

    /// Cosine distance, 1 − cos: 0 for the same meaning. (NLEmbedding's own `distance` is √(2·this).)
    static func distance(_ a: String, _ b: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let x = vector(a), let y = vector(b), x.count == y.count else { return nil }
        var dot = 0.0, nx = 0.0, ny = 0.0
        for i in x.indices { dot += x[i] * y[i]; nx += x[i] * x[i]; ny += y[i] * y[i] }
        guard nx > 0, ny > 0 else { return nil }
        let d = 1 - dot / (nx.squareRoot() * ny.squareRoot())
        return d.isFinite ? d : nil
    }
    #else
    static func distance(_ a: String, _ b: String) -> Double? { nil }
    #endif
}
