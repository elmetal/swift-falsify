/// A set of Unicode scalars that text generators draw from.
///
/// An alphabet also defines the order in which characters shrink: `"0"` is the simplest character,
/// followed by the remaining digits and the uppercase letters, then everything else.
public struct Alphabet: Sendable, Hashable {
    /// Sorted, non-overlapping, non-adjacent ranges of scalar values.
    let ranges: [ClosedRange<UInt32>]
    /// The rank of the first scalar of each range.
    private let offsets: [Int]
    /// The number of scalars in the alphabet.
    let count: Int
    private let rankOfZero: Int
    private let rankOfZ: Int

    init(scalarValueRanges: [ClosedRange<UInt32>]) {
        var pieces: [ClosedRange<UInt32>] = []
        for range in scalarValueRanges {
            let upper = min(range.upperBound, 0x10FFFF)
            guard range.lowerBound <= upper else { continue }
            // Surrogate code points are not Unicode scalars.
            if range.lowerBound < 0xD800 {
                pieces.append(range.lowerBound...min(upper, 0xD7FF))
            }
            if upper > 0xDFFF {
                pieces.append(max(range.lowerBound, 0xE000)...upper)
            }
        }
        pieces.sort { $0.lowerBound < $1.lowerBound }
        var merged: [ClosedRange<UInt32>] = []
        for piece in pieces {
            if let last = merged.last, piece.lowerBound <= last.upperBound &+ 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, piece.upperBound)
            } else {
                merged.append(piece)
            }
        }
        precondition(!merged.isEmpty, "An alphabet must contain at least one Unicode scalar")

        var offsets: [Int] = []
        var count = 0
        for range in merged {
            offsets.append(count)
            count += Int(range.upperBound - range.lowerBound) + 1
        }
        self.ranges = merged
        self.offsets = offsets
        self.count = count
        self.rankOfZero = min(Self.rank(above: 0x30, in: merged, offsets: offsets), count - 1)
        self.rankOfZ = min(Self.rank(above: 0x5A, in: merged, offsets: offsets), count - 1)
    }

    /// Creates an alphabet from ranges of Unicode scalars.
    ///
    /// - Parameter ranges: The ranges of scalars to include. They may overlap.
    public init(_ ranges: ClosedRange<Unicode.Scalar>...) {
        self.init(scalarValueRanges: ranges.map { $0.lowerBound.value...$0.upperBound.value })
    }

    /// Creates an alphabet from the Unicode scalars of a string.
    ///
    /// - Parameter string: A non-empty string whose scalars make up the alphabet.
    public init(charactersIn string: String) {
        self.init(scalarValueRanges: string.unicodeScalars.map { $0.value...$0.value })
    }

    /// Every Unicode scalar.
    public static let unicode = Alphabet(scalarValueRanges: [0...0x10FFFF])

    /// The 128 ASCII characters, including control characters.
    public static let ascii = Alphabet(scalarValueRanges: [0...0x7F])

    /// The printable ASCII characters, from space to tilde.
    public static let printableASCII = Alphabet(scalarValueRanges: [0x20...0x7E])

    /// The ASCII letters `a` to `z` and `A` to `Z`.
    public static let asciiLetters = Alphabet(scalarValueRanges: [0x41...0x5A, 0x61...0x7A])

    /// The ASCII digits `0` to `9`.
    public static let asciiDigits = Alphabet(scalarValueRanges: [0x30...0x39])

    /// Returns an alphabet containing the scalars of both alphabets.
    ///
    /// - Parameter other: The alphabet to combine with this one.
    /// - Returns: The union of the two alphabets.
    public func union(_ other: Alphabet) -> Alphabet {
        Alphabet(scalarValueRanges: ranges + other.ranges)
    }

    /// Whether the alphabet contains the given scalar.
    ///
    /// - Parameter scalar: The scalar to look for.
    /// - Returns: `true` if the scalar belongs to the alphabet.
    public func contains(_ scalar: Unicode.Scalar) -> Bool {
        rank(of: scalar) != nil
    }

    /// The number of scalars smaller than `value`.
    private static func rank(
        above value: UInt32,
        in ranges: [ClosedRange<UInt32>],
        offsets: [Int]
    ) -> Int {
        var rank = 0
        for (range, offset) in zip(ranges, offsets) {
            if value > range.upperBound {
                rank = offset + Int(range.upperBound - range.lowerBound) + 1
            } else if value > range.lowerBound {
                return offset + Int(value - range.lowerBound)
            } else {
                return offset
            }
        }
        return rank
    }

    /// The position of a scalar among the alphabet's scalars in ascending order.
    func rank(of scalar: Unicode.Scalar) -> Int? {
        var low = 0
        var high = ranges.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let range = ranges[middle]
            if scalar.value < range.lowerBound {
                high = middle - 1
            } else if scalar.value > range.upperBound {
                low = middle + 1
            } else {
                return offsets[middle] + Int(scalar.value - range.lowerBound)
            }
        }
        return nil
    }

    /// The scalar at a position among the alphabet's scalars in ascending order.
    func scalar(atRank rank: Int) -> Unicode.Scalar {
        precondition(rank >= 0 && rank < count, "Rank out of bounds")
        var low = 0
        var high = ranges.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if offsets[middle] <= rank {
                low = middle
            } else {
                high = middle - 1
            }
        }
        let value = ranges[low].lowerBound + UInt32(rank - offsets[low])
        // Surrogates were removed on creation, so every remaining value is a valid scalar.
        return Unicode.Scalar(value)!
    }

    /// The position of a scalar in the shrink order, where `0` is the simplest scalar.
    func shrinkIndex(of scalar: Unicode.Scalar) -> Int? {
        guard let rank = rank(of: scalar) else { return nil }
        guard rank <= rankOfZ else { return rank }
        let span = rankOfZ - rankOfZero
        return rank >= rankOfZero ? rank - rankOfZero : rankOfZero + span - rank
    }

    /// The scalar at a position in the shrink order.
    func scalar(atShrinkIndex index: Int) -> Unicode.Scalar {
        guard index <= rankOfZ else { return scalar(atRank: index) }
        let span = rankOfZ - rankOfZero
        return scalar(atRank: index <= span ? index + rankOfZero : rankOfZero - (index - span))
    }
}
