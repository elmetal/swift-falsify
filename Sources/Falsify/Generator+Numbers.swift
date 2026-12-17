extension Generator where Value == Bool {
    /// A generator of Boolean values that shrinks towards `false`.
    ///
    /// - Returns: A generator of `true` and `false`.
    public static func bool() -> Generator<Bool> {
        Generator(label: Label.boolean) { testCase in
            try testCase.drawBoolean()
        }
    }
}

extension Generator where Value: FixedWidthInteger & Sendable {
    /// A generator of integers in a closed range.
    ///
    /// Values shrink towards zero, or towards the bound closest to zero when the range does not
    /// contain it. Integer types wider than 64 bits are not supported.
    ///
    /// - Parameter range: The range of values to generate.
    /// - Returns: A generator of integers in `range`.
    public static func integer(in range: ClosedRange<Value>) -> Generator<Value> {
        precondition(Value.bitWidth <= 64, "Integer types wider than 64 bits are not supported")
        let constraints = IntegerConstraints(
            min: Int128(range.lowerBound), max: Int128(range.upperBound))
        return Generator(label: Label.integer) { testCase in
            Value(try testCase.drawInteger(constraints))
        }
    }

    /// A generator of integers in a half-open range.
    ///
    /// Values shrink towards zero, or towards the bound closest to zero when the range does not
    /// contain it. Integer types wider than 64 bits are not supported.
    ///
    /// - Parameter range: The range of values to generate. Must not be empty.
    /// - Returns: A generator of integers in `range`.
    public static func integer(in range: Range<Value>) -> Generator<Value> {
        precondition(!range.isEmpty, "Cannot generate integers in an empty range")
        return integer(in: range.lowerBound...(range.upperBound - 1))
    }

    /// A generator of every integer of the type.
    ///
    /// Values shrink towards zero. Integer types wider than 64 bits are not supported.
    ///
    /// - Returns: A generator of integers between `Value.min` and `Value.max`.
    public static func integer() -> Generator<Value> {
        integer(in: Value.min...Value.max)
    }
}

extension Generator where Value == Int {
    /// A generator of `Int` values in a closed range.
    ///
    /// Values shrink towards zero, or towards the bound closest to zero when the range does not
    /// contain it.
    ///
    /// - Parameter range: The range of values to generate. Defaults to every `Int`.
    /// - Returns: A generator of integers in `range`.
    public static func int(in range: ClosedRange<Int> = .min ... .max) -> Generator<Int> {
        integer(in: range)
    }

    /// A generator of `Int` values in a half-open range.
    ///
    /// Values shrink towards zero, or towards the bound closest to zero when the range does not
    /// contain it.
    ///
    /// - Parameter range: The range of values to generate. Must not be empty.
    /// - Returns: A generator of integers in `range`.
    public static func int(in range: Range<Int>) -> Generator<Int> {
        integer(in: range)
    }
}

extension Generator where Value == Double {
    /// A generator of `Double` values in a closed range.
    ///
    /// Values shrink towards zero and towards values with few fractional digits. The bounds may be
    /// infinite, in which case infinity is generated too.
    ///
    /// - Parameter range: The range of values to generate.
    /// - Returns: A generator of floating-point values in `range`.
    public static func double(in range: ClosedRange<Double>) -> Generator<Double> {
        let constraints = FloatConstraints(
            min: range.lowerBound, max: range.upperBound, allowsNaN: false)
        return Generator(label: Label.float) { testCase in
            try testCase.drawFloat(constraints)
        }
    }

    /// A generator of every `Double` value.
    ///
    /// Values shrink towards zero and towards values with few fractional digits.
    ///
    /// - Parameters:
    ///   - allowNaN: Whether to generate NaN.
    ///   - allowInfinity: Whether to generate positive and negative infinity.
    /// - Returns: A generator of floating-point values.
    public static func double(
        allowNaN: Bool = true,
        allowInfinity: Bool = true
    ) -> Generator<Double> {
        let bound = allowInfinity ? Double.infinity : Double.greatestFiniteMagnitude
        let constraints = FloatConstraints(min: -bound, max: bound, allowsNaN: allowNaN)
        return Generator(label: Label.float) { testCase in
            try testCase.drawFloat(constraints)
        }
    }
}

extension Generator where Value == Float {
    /// A generator of `Float` values in a closed range.
    ///
    /// Values shrink towards zero and towards values with few fractional digits. The bounds may be
    /// infinite, in which case infinity is generated too.
    ///
    /// - Parameter range: The range of values to generate.
    /// - Returns: A generator of floating-point values in `range`.
    public static func float(in range: ClosedRange<Float>) -> Generator<Float> {
        // Rounding a double between two floats never leaves the range they span.
        Generator<Double>.double(in: Double(range.lowerBound)...Double(range.upperBound))
            .map { Float($0) }
    }

    /// A generator of every `Float` value.
    ///
    /// Values shrink towards zero and towards values with few fractional digits.
    ///
    /// - Parameters:
    ///   - allowNaN: Whether to generate NaN.
    ///   - allowInfinity: Whether to generate positive and negative infinity.
    /// - Returns: A generator of floating-point values.
    public static func float(allowNaN: Bool = true, allowInfinity: Bool = true) -> Generator<Float>
    {
        let bound = Double(allowInfinity ? Float.infinity : Float.greatestFiniteMagnitude)
        let constraints = FloatConstraints(min: -bound, max: bound, allowsNaN: allowNaN)
        return Generator(label: Label.float) { testCase in
            Float(try testCase.drawFloat(constraints))
        }
    }
}
