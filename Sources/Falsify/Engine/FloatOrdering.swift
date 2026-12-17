/// The shrink order of floating-point values.
///
/// Mirrors Hypothesis: non-negative integral values order as the integer they hold, every other
/// value orders after them (fewer fractional bits first), and negative values order after all
/// non-negative ones.
enum FloatOrdering {
    private static let mantissaBits: UInt64 = 52
    private static let mantissaMask: UInt64 = (1 << 52) - 1
    private static let exponentBias = 1023
    private static let maxExponent: UInt64 = 2047

    /// The position of the value with the given bit pattern in the shrink order.
    static func index(ofBitPattern bits: UInt64) -> UInt128 {
        let sign = bits >> 63
        let magnitude = bits & ~(1 << 63)
        return (UInt128(sign) << 64) | UInt128(lex(ofMagnitudeBits: magnitude))
    }

    /// Whether one value comes before another in the shrink order.
    static func isSimpler(_ lhs: Double, than rhs: Double) -> Bool {
        index(ofBitPattern: lhs.bitPattern) < index(ofBitPattern: rhs.bitPattern)
    }

    static func lex(ofMagnitudeBits bits: UInt64) -> UInt64 {
        let value = Double(bitPattern: bits)
        if value.isFinite, value < 0x1p56, value == value.rounded(.towardZero) {
            return UInt64(value)
        }
        let exponent = bits >> mantissaBits
        let mantissa = reorderedMantissa(bits & mantissaMask, exponent: exponent)
        return (1 << 63) | (encodedExponent(exponent) << mantissaBits) | mantissa
    }

    /// Orders exponents so that values at or above one come first, then values ever closer to zero,
    /// then infinity and NaN.
    private static func encodedExponent(_ exponent: UInt64) -> UInt64 {
        if exponent == maxExponent {
            return maxExponent
        }
        if exponent >= UInt64(exponentBias) {
            return exponent - UInt64(exponentBias)
        }
        return 1024 + (UInt64(exponentBias) - 1 - exponent)
    }

    /// Reverses the fractional bits of the mantissa so that fewer fractional bits order first.
    private static func reorderedMantissa(_ mantissa: UInt64, exponent: UInt64) -> UInt64 {
        let unbiased = Int(exponent) - exponentBias
        if unbiased <= 0 {
            return reversedBits(mantissa, count: mantissaBits)
        }
        if unbiased <= 51 {
            let fractionalBits = mantissaBits - UInt64(unbiased)
            let fractionalMask: UInt64 = (1 << fractionalBits) - 1
            let fraction = mantissa & fractionalMask
            return (mantissa ^ fraction) | reversedBits(fraction, count: fractionalBits)
        }
        return mantissa
    }

    private static func reversedBits(_ value: UInt64, count: UInt64) -> UInt64 {
        var result: UInt64 = 0
        for bit in 0..<count where value & (1 << bit) != 0 {
            result |= 1 << (count - 1 - bit)
        }
        return result
    }

    /// Compares two values treating negative zero as smaller than positive zero.
    static func signAwareLessThanOrEqual(_ lhs: Double, _ rhs: Double) -> Bool {
        if lhs == 0, rhs == 0 {
            return lhs.sign == .minus || rhs.sign == .plus
        }
        return lhs <= rhs
    }
}
