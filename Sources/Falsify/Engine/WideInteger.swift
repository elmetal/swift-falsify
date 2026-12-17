/// An integer wide enough to hold every value of every integer type up to 64 bits, signed or not.
///
/// Stored as two 64-bit halves rather than as an `Int128` because Swift 6.4 miscompiles unoptimized
/// `async` functions that take or capture 128-bit integers. All arithmetic happens through `value`,
/// in synchronous code only.
struct WideInteger: Hashable, Comparable, Sendable {
    private var high: Int64
    private var low: UInt64

    init(_ value: Int128) {
        high = Int64(truncatingIfNeeded: value >> 64)
        low = UInt64(truncatingIfNeeded: value)
    }

    var value: Int128 {
        (Int128(high) << 64) | Int128(low)
    }

    static func < (lhs: WideInteger, rhs: WideInteger) -> Bool {
        lhs.value < rhs.value
    }
}

extension WideInteger: ExpressibleByIntegerLiteral {
    init(integerLiteral value: Int64) {
        self.init(Int128(value))
    }
}
