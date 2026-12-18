/// A single recorded decision made while generating a test case.
///
/// A test case is fully described by its sequence of choices; replaying the same sequence
/// reproduces the same values. Shrinking works on this sequence instead of on generated values.
enum Choice: Hashable, Sendable {
    case integer(WideInteger)
    case boolean(Bool)
    /// A floating-point value, stored as its bit pattern so that NaN and signed zeros stay distinct.
    case float(UInt64)
    case string([Unicode.Scalar])
    case bytes([UInt8])

    /// How much of the test case's size budget the choice consumes.
    var cost: Int {
        switch self {
        case .integer, .boolean, .float: 1
        case .string(let scalars): 1 + scalars.count
        case .bytes(let bytes): 1 + bytes.count
        }
    }
}

struct IntegerConstraints: Sendable {
    var min: WideInteger
    var max: WideInteger
    /// The value integers shrink towards.
    ///
    /// Always inside `min...max`.
    var shrinkTowards: WideInteger

    init(min: Int128, max: Int128) {
        precondition(min <= max, "Integer bounds are out of order")
        self.min = WideInteger(min)
        self.max = WideInteger(max)
        self.shrinkTowards = WideInteger(Swift.min(Swift.max(0, min), max))
    }

    func permits(_ value: WideInteger) -> Bool {
        value >= min && value <= max
    }

    /// How far a value is from the shrink target, and on which side of it.
    func distance(of value: WideInteger) -> (magnitude: UInt64, isBelow: Bool) {
        let target = shrinkTowards.value
        let isBelow = value.value < target
        let magnitude = isBelow ? target - value.value : value.value - target
        return (UInt64(magnitude), isBelow)
    }

    /// The permitted value at a distance from the shrink target, if there is one.
    func value(atDistance magnitude: UInt64, below isBelow: Bool) -> WideInteger? {
        let target = shrinkTowards.value
        let value = WideInteger(isBelow ? target - Int128(magnitude) : target + Int128(magnitude))
        return permits(value) ? value : nil
    }

    /// The permitted value a number of steps above or below another value, if there is one.
    func value(_ value: WideInteger, movedBy amount: UInt64, up isUp: Bool) -> WideInteger? {
        let moved = WideInteger(isUp ? value.value + Int128(amount) : value.value - Int128(amount))
        return permits(moved) ? moved : nil
    }
}

struct FloatConstraints: Sendable {
    var min: Double
    var max: Double
    var allowsNaN: Bool

    func permits(_ value: Double) -> Bool {
        if value.isNaN {
            return allowsNaN
        }
        return FloatOrdering.signAwareLessThanOrEqual(min, value)
            && FloatOrdering.signAwareLessThanOrEqual(value, max)
    }

    /// The permitted value that comes first in the shrink order.
    var simplest: Double {
        if permits(0.0) {
            return 0.0
        }
        if min > 0 {
            let integral = min.rounded(.up)
            return integral <= max ? integral : min
        }
        if max == 0 {
            return max
        }
        let integral = max.rounded(.down)
        return integral >= min ? integral : max
    }
}

struct StringConstraints: Sendable {
    var alphabet: Alphabet
    var minSize: Int
    var maxSize: Int
}

struct BytesConstraints: Sendable {
    var minSize: Int
    var maxSize: Int
}

/// The position of a choice in the shrink order of its kind.
///
/// Smaller keys are simpler.
struct ChoiceKey: Comparable {
    /// The upper and lower half of a 128-bit position.
    var high: UInt64
    var low: UInt64
    var elements: [UInt32] = []

    init(_ position: UInt128, elements: [UInt32] = []) {
        self.high = UInt64(truncatingIfNeeded: position >> 64)
        self.low = UInt64(truncatingIfNeeded: position)
        self.elements = elements
    }

    static func < (lhs: ChoiceKey, rhs: ChoiceKey) -> Bool {
        if lhs.high != rhs.high {
            return lhs.high < rhs.high
        }
        if lhs.low != rhs.low {
            return lhs.low < rhs.low
        }
        return lhs.elements.lexicographicallyPrecedes(rhs.elements)
    }
}

/// The conditions a choice had to satisfy when it was drawn.
enum Constraints: Sendable {
    case integer(IntegerConstraints)
    case boolean(probability: Double)
    case float(FloatConstraints)
    case string(StringConstraints)
    case bytes(BytesConstraints)

    /// Whether a choice of a previous run can be reused for a draw with these constraints.
    func permits(_ choice: Choice) -> Bool {
        switch (self, choice) {
        case (.integer(let constraints), .integer(let value)):
            return constraints.permits(value)
        case (.boolean(let probability), .boolean(let value)):
            if probability <= 0 { return !value }
            if probability >= 1 { return value }
            return true
        case (.float(let constraints), .float(let bits)):
            return constraints.permits(Double(bitPattern: bits))
        case (.string(let constraints), .string(let scalars)):
            return scalars.count >= constraints.minSize && scalars.count <= constraints.maxSize
                && scalars.allSatisfy { constraints.alphabet.contains($0) }
        case (.bytes(let constraints), .bytes(let bytes)):
            return bytes.count >= constraints.minSize && bytes.count <= constraints.maxSize
        default:
            return false
        }
    }

    /// The permitted choice that comes first in the shrink order.
    var simplest: Choice {
        switch self {
        case .integer(let constraints):
            return .integer(constraints.shrinkTowards)
        case .boolean(let probability):
            return .boolean(probability >= 1)
        case .float(let constraints):
            return .float(constraints.simplest.bitPattern)
        case .string(let constraints):
            let scalar = constraints.alphabet.scalar(atShrinkIndex: 0)
            return .string(Array(repeating: scalar, count: constraints.minSize))
        case .bytes(let constraints):
            return .bytes(Array(repeating: 0, count: constraints.minSize))
        }
    }

    /// The position of a choice in the shrink order implied by these constraints.
    func key(for choice: Choice) -> ChoiceKey {
        switch (self, choice) {
        case (.integer(let constraints), .integer(let value)):
            // Order by distance from the shrink target, preferring the upper side on ties.
            let (magnitude, isBelow) = constraints.distance(of: value)
            let distance = UInt128(magnitude)
            if isBelow {
                return ChoiceKey(2 * distance)
            }
            return ChoiceKey(distance == 0 ? 0 : 2 * distance - 1)
        case (_, .integer(let value)):
            return ChoiceKey(UInt128(value.value.magnitude))
        case (_, .boolean(let value)):
            return ChoiceKey(value ? 1 : 0)
        case (_, .float(let bits)):
            return ChoiceKey(FloatOrdering.index(ofBitPattern: bits))
        case (.string(let constraints), .string(let scalars)):
            let indices = scalars.map { scalar in
                constraints.alphabet.shrinkIndex(of: scalar).map(UInt32.init) ?? .max
            }
            return ChoiceKey(UInt128(scalars.count), elements: indices)
        case (_, .string(let scalars)):
            return ChoiceKey(UInt128(scalars.count), elements: scalars.map(\.value))
        case (_, .bytes(let bytes)):
            return ChoiceKey(UInt128(bytes.count), elements: bytes.map(UInt32.init))
        }
    }
}

/// A choice together with the constraints it was drawn under.
struct ChoiceNode: Sendable {
    var value: Choice
    var constraints: Constraints
    /// Whether the generator dictated the value, in which case it cannot be shrunk.
    var wasForced: Bool

    var key: ChoiceKey {
        constraints.key(for: value)
    }

    /// Whether the value is known to come first in the shrink order of its constraints.
    ///
    /// The simplest float of a range that contains neither zero nor an integer is an endpoint, which
    /// need not be first in the shrink order, so such values are never reported as simplest.
    var isSimplest: Bool {
        guard value == constraints.simplest else { return false }
        if case .float(let bits) = value {
            let float = Double(bitPattern: bits)
            return float == float.rounded(.towardZero)
        }
        return true
    }
}

/// Whether one choice sequence is strictly simpler than another.
///
/// Shorter sequences are simpler; sequences of equal length compare choice by choice.
func isSimpler(
    _ lhs: some Collection<ChoiceNode>,
    than rhs: some Collection<ChoiceNode>
) -> Bool {
    if lhs.count != rhs.count {
        return lhs.count < rhs.count
    }
    for (left, right) in zip(lhs, rhs) {
        let leftKey = left.key
        let rightKey = right.key
        if leftKey != rightKey {
            return leftKey < rightKey
        }
    }
    return false
}

// MARK: - Random generation

extension Constraints {
    /// Draws a random choice that satisfies the constraints.
    func random(using generator: inout Xoshiro256) -> Choice {
        switch self {
        case .integer(let constraints):
            return .integer(Self.randomInteger(constraints, using: &generator))
        case .boolean(let probability):
            if probability <= 0 { return .boolean(false) }
            if probability >= 1 { return .boolean(true) }
            return .boolean(Double.random(in: 0..<1, using: &generator) < probability)
        case .float(let constraints):
            return .float(Self.randomFloat(constraints, using: &generator).bitPattern)
        case .string(let constraints):
            let alphabet = constraints.alphabet
            let count = Self.randomSize(
                min: constraints.minSize, max: constraints.maxSize, using: &generator)
            var scalars: [Unicode.Scalar] = []
            scalars.reserveCapacity(count)
            for _ in 0..<count {
                // Large alphabets are mostly obscure code points, so favor the simple ones.
                if alphabet.count > 256, Int.random(in: 0..<5, using: &generator) == 0 {
                    let index = Int.random(in: 0..<256, using: &generator)
                    scalars.append(alphabet.scalar(atShrinkIndex: index))
                } else {
                    let rank = Int.random(in: 0..<alphabet.count, using: &generator)
                    scalars.append(alphabet.scalar(atRank: rank))
                }
            }
            return .string(scalars)
        case .bytes(let constraints):
            let count = Self.randomSize(
                min: constraints.minSize, max: constraints.maxSize, using: &generator)
            return .bytes(
                (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        }
    }

    /// The average number of elements to aim for in a collection with the given size bounds.
    static func averageSize(min: Int, max: Int) -> Double {
        let lower = Double(min)
        return Swift.min(Swift.max(lower * 2, lower + 5), 0.5 * (lower + Double(max)))
    }

    /// The probability of adding another element so that sizes average `averageSize(min:max:)`.
    static func continueProbability(min: Int, max: Int) -> Double {
        let extra = averageSize(min: min, max: max) - Double(min)
        return 1 - 1 / (1 + extra)
    }

    private static func randomSize(min: Int, max: Int, using generator: inout Xoshiro256) -> Int {
        let probability = continueProbability(min: min, max: max)
        var size = min
        while size < max, Double.random(in: 0..<1, using: &generator) < probability {
            size += 1
        }
        return size
    }

    private static func randomInteger(
        _ constraints: IntegerConstraints,
        using generator: inout Xoshiro256
    ) -> WideInteger {
        let min = constraints.min.value
        let max = constraints.max.value
        let target = constraints.shrinkTowards.value
        guard min < max else { return constraints.min }

        let roll = Int.random(in: 0..<100, using: &generator)
        if roll < 5 {
            // Boundary values are where off-by-one errors live.
            let candidates = [min, max, target, min + 1, max - 1, target + 1, target - 1]
            let permitted = candidates.filter { $0 >= min && $0 <= max }
            return WideInteger(permitted.randomElement(using: &generator)!)
        }
        if UInt128(max - min) >> 24 != 0, roll < 88 {
            // In wide ranges uniform sampling almost never produces small values, so most draws
            // are confined to a window around the shrink target.
            let bits: Int128
            switch Int.random(in: 0..<14, using: &generator) {
            case 0..<4: bits = 8
            case 4..<12: bits = 16
            case 12: bits = 32
            default: bits = 64
            }
            let half = Int128(1) << (bits - 1)
            let lower = Swift.max(min, target - half)
            let upper = Swift.min(max, target + half)
            return WideInteger(Int128.random(in: lower...upper, using: &generator))
        }
        return WideInteger(Int128.random(in: min...max, using: &generator))
    }

    private static let interestingFloats: [Double] = {
        let magnitudes: [Double] = [
            0.0, 1.0, 0.5, 1.5, 2.0, 0.1, 1.0 / 3.0, 10.0, 1e-5, 1e15,
            .ulpOfOne, 1.0 + .ulpOfOne, 1.0 - .ulpOfOne / 2,
            .leastNonzeroMagnitude, .leastNormalMagnitude, .greatestFiniteMagnitude,
            0x1p53, 0x1p53 - 1, 0x1p53 + 2, .infinity,
        ]
        return magnitudes + magnitudes.map { -$0 } + [.nan]
    }()

    private static func randomFloat(
        _ constraints: FloatConstraints,
        using generator: inout Xoshiro256
    ) -> Double {
        let min = constraints.min
        let max = constraints.max
        if min.bitPattern == max.bitPattern {
            return min
        }

        let roll = Int.random(in: 0..<100, using: &generator)
        if roll < 10 {
            let candidates =
                (interestingFloats + [min, max, min.nextUp, max.nextDown])
                .filter(constraints.permits)
            if let candidate = candidates.randomElement(using: &generator) {
                return candidate
            }
        } else if roll < 35 {
            // Small values with few fractional bits.
            let whole = Double(Int.random(in: -1000...1000, using: &generator))
            let denominator = Double(1 << Int.random(in: 0...4, using: &generator))
            let numerator = Double(Int.random(in: 0..<Int(denominator), using: &generator))
            let candidate = whole + numerator / denominator
            if constraints.permits(candidate) {
                return candidate
            }
        } else if roll < 65 {
            // A random bit pattern covers every order of magnitude.
            let candidate = Double(bitPattern: generator.next())
            if candidate.isFinite, constraints.permits(candidate) {
                return candidate
            }
        }

        // Uniform over the finite part of the range.
        let lower = Swift.max(min, -Double.greatestFiniteMagnitude)
        let upper = Swift.min(max, Double.greatestFiniteMagnitude)
        guard lower <= upper else {
            // Both bounds are the same infinity.
            return min
        }
        let fraction = Double.random(in: 0...1, using: &generator)
        let candidate = lower * (1 - fraction) + upper * fraction
        let clamped = Swift.min(Swift.max(candidate, lower), upper)
        return constraints.permits(clamped) ? clamped : constraints.simplest
    }
}
