import Foundation

/// A small seeded random generator (SplitMix64) for identity generation. The standard library's
/// shuffling and random picks may change between Swift versions; this one, with its own picking
/// helpers, gives the same companion for the same seed on every device and every release.
public struct IdentityRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// A whole number in 0..<upperBound (0 when the bound is not positive). The tiny modulo bias is
    /// irrelevant at these sizes.
    public mutating func integer(below upperBound: Int) -> Int {
        guard upperBound > 0 else { return 0 }
        return Int(next() % UInt64(upperBound))
    }

    /// A whole number within the closed range.
    public mutating func integer(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + integer(below: range.upperBound - range.lowerBound + 1)
    }

    /// A number in 0..<1, from the top 53 bits.
    public mutating func unitFraction() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    /// A number within the range.
    public mutating func fraction(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + unitFraction() * (range.upperBound - range.lowerBound)
    }

    /// A Fisher-Yates shuffle that depends only on this generator.
    public mutating func shuffled<Element>(_ elements: [Element]) -> [Element] {
        var result = elements
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, to: 0, by: -1) {
            let swapIndex = integer(below: index + 1)
            if swapIndex != index { result.swapAt(index, swapIndex) }
        }
        return result
    }

    /// One element, or nil from an empty list.
    public mutating func pick<Element>(_ elements: [Element]) -> Element? {
        guard !elements.isEmpty else { return nil }
        return elements[integer(below: elements.count)]
    }
}
