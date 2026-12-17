extension Gen where Value == String {
    /// A generator of strings.
    ///
    /// Strings shrink towards shorter strings of simpler characters, where `"0"` is the simplest
    /// character of an alphabet that contains it.
    ///
    /// - Parameters:
    ///   - alphabet: The Unicode scalars the strings are made of.
    ///   - count: The acceptable number of Unicode scalars, such as `1...`, `..<10` or `2...5`.
    ///     Because scalars can combine into a single `Character`, a string may have fewer
    ///     characters than scalars.
    /// - Returns: A generator of strings whose number of scalars is in `count`.
    public static func string(
        of alphabet: Alphabet = .unicode,
        count: some RangeExpression<Int> = 0...
    ) -> Gen<String> {
        let (minCount, maxCount) = Repetition.bounds(count)
        let constraints = StringConstraints(
            alphabet: alphabet, minSize: minCount, maxSize: maxCount)
        return Gen(label: Label.string) { testCase in
            var view = String.UnicodeScalarView()
            view.append(contentsOf: try testCase.drawString(constraints))
            return String(view)
        }
    }
}

extension Gen where Value == String {
    /// A generator of strings with a fixed number of Unicode scalars.
    ///
    /// - Parameters:
    ///   - alphabet: The Unicode scalars the strings are made of.
    ///   - count: The number of Unicode scalars.
    /// - Returns: A generator of strings with exactly `count` scalars.
    public static func string(of alphabet: Alphabet = .unicode, count: Int) -> Gen<String> {
        string(of: alphabet, count: count...count)
    }
}

extension Gen where Value == Unicode.Scalar {
    /// A generator of Unicode scalars.
    ///
    /// - Parameter alphabet: The scalars to choose from.
    /// - Returns: A generator of the scalars of `alphabet` that shrinks towards its simplest scalar.
    public static func unicodeScalar(in alphabet: Alphabet = .unicode) -> Gen<Unicode.Scalar> {
        let constraints = IntegerConstraints(min: 0, max: Int128(alphabet.count - 1))
        return Gen(label: Label.scalar) { testCase in
            alphabet.scalar(atShrinkIndex: Int(try testCase.drawInteger(constraints)))
        }
    }
}

extension Gen where Value == Character {
    /// A generator of characters that consist of a single Unicode scalar.
    ///
    /// - Parameter alphabet: The scalars to choose from.
    /// - Returns: A generator of characters that shrinks towards the simplest scalar of `alphabet`.
    public static func character(in alphabet: Alphabet = .unicode) -> Gen<Character> {
        Gen<Unicode.Scalar>.unicodeScalar(in: alphabet).map { Character($0) }
    }
}
