import CoreGraphics

/// The cache key for a line's reading: a fingerprint of its ink (relative to the line,
/// so moving a line keeps its reading), each stroke's mode, and the recognizer version.
///
/// Stable across launches (unlike Swift's `Hasher`, which is seeded per process), so
/// readings can be saved with the note and reused when it opens again.
public struct LineKey: Hashable, Codable, Sendable, CustomStringConvertible {
    public let value: UInt64

    public init(value: UInt64) {
        self.value = value
    }

    /// - Parameters:
    ///   - strokes: Each stroke's fingerprint and origin (from `StrokePrint`), in drawing order.
    ///   - modes: Each stroke's mode, parallel to `strokes`.
    ///   - recognizerVersion: Changes whenever a recognizer would read the same ink differently.
    public init(strokes: [StrokePrint], modes: [InkMode], recognizerVersion: String) {
        var hash = FNV1a()
        hash.combine(recognizerVersion)
        guard let first = strokes.first else {
            value = hash.value
            return
        }
        var origin = first.origin
        for stroke in strokes.dropFirst() {
            origin = SIMD2(min(origin.x, stroke.origin.x), min(origin.y, stroke.origin.y))
        }
        for (stroke, mode) in zip(strokes, modes) {
            hash.combine(stroke.fingerprint)
            hash.combine(StrokePrint.quantize(stroke.origin.x - origin.x))
            hash.combine(StrokePrint.quantize(stroke.origin.y - origin.y))
            hash.combine(mode.rawValue)
        }
        value = hash.value
    }

    public var description: String { String(value, radix: 16) }
}

/// A stroke's shape, independent of where it sits: a fingerprint of its points
/// relative to its own top-left corner, plus that corner in page coordinates.
public struct StrokePrint: Hashable, Sendable {
    public let fingerprint: UInt64
    public let origin: SIMD2<Float>

    public init(points: [SIMD2<Float>]) {
        guard let first = points.first else {
            fingerprint = 0
            origin = .zero
            return
        }
        var minimum = first
        for point in points {
            minimum = SIMD2(min(minimum.x, point.x), min(minimum.y, point.y))
        }
        var hash = FNV1a()
        hash.combine(UInt64(points.count))
        for point in points {
            hash.combine(Self.quantize(point.x - minimum.x))
            hash.combine(Self.quantize(point.y - minimum.y))
        }
        fingerprint = hash.value
        origin = minimum
    }

    /// Quarter-point precision: finer than any visible difference, coarse enough that
    /// float noise from moving a stroke and back doesn't change the key.
    static func quantize(_ value: Float) -> UInt64 {
        UInt64(bitPattern: Int64((value * 4).rounded()))
    }
}

/// 64-bit FNV-1a: small, fast, and the same on every run.
struct FNV1a {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func combine(_ word: UInt64) {
        var word = word
        for _ in 0..<8 {
            value ^= word & 0xff
            value &*= 0x0000_0100_0000_01b3
            word >>= 8
        }
    }

    mutating func combine(_ string: String) {
        for byte in string.utf8 {
            value ^= UInt64(byte)
            value &*= 0x0000_0100_0000_01b3
        }
        combine(UInt64(string.utf8.count))
    }
}
