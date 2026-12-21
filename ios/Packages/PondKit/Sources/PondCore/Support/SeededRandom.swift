import Foundation

/// Deterministic PRNG (SplitMix64). The feed and stories must be reproducible for a given
/// seed so they stay stable within a session and are testable; never use `SystemRandomNumberGenerator`
/// inside the engines.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    /// Seed from any mix of strings/integers, stable across launches and platforms
    /// (unlike `Hasher`, which is randomly seeded per process).
    public init(_ parts: CustomStringConvertible...) {
        state = SeededRandom.hash(parts.map(\.description).joined(separator: "\u{1F}"))
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in 0..<1.
    public mutating func unit() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    /// FNV-1a 64-bit.
    public static func hash(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}

extension Array {
    /// Weighted sampling without replacement (Efraimidis-Spirakis). Elements with weight <= 0 are never picked.
    public func weightedSample(_ count: Int, using rng: inout SeededRandom, weight: (Element) -> Double) -> [Element] {
        guard count > 0 else { return [] }
        var keyed: [(Double, Int)] = []
        keyed.reserveCapacity(self.count)
        for (index, element) in enumerated() {
            let w = weight(element)
            guard w > 0 else { continue }
            let u = Swift.max(rng.unit(), 1e-12)
            keyed.append((log(u) / w, index))
        }
        keyed.sort { $0.0 > $1.0 }
        return keyed.prefix(count).map { self[$0.1] }
    }
}
