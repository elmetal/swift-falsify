/// A generator of random values of one type.
///
/// Generators are built from the static factory methods on `Generator`, such as `int(in:)` and
/// `array(of:count:)`, and refined with combinators such as ``map(_:)`` and ``filter(_:)``:
///
/// ```swift
/// let evenNumbers = Generator.int(in: 0...1000).map { $0 * 2 }
/// let names = Generator.string(of: .asciiLetters, count: 1...12)
/// ```
///
/// There is no separate shrinking logic to write: counterexamples are simplified by shrinking the
/// random choices a generator made, so every value a generator can produce shrinks to another value
/// the same generator can produce.
public struct Generator<Value>: Sendable {
    let label: UInt64
    let generate: @Sendable (TestCase) throws -> Value

    init(label: UInt64, _ generate: @escaping @Sendable (TestCase) throws -> Value) {
        self.label = label
        self.generate = generate
    }

    /// Creates a generator from a function that draws values from a test case.
    ///
    /// Use this to compose generators imperatively when combinators become awkward:
    ///
    /// ```swift
    /// let sortedPair = Generator<(Int, Int)> { testCase in
    ///     let low = try testCase.draw(.int(in: 0...100))
    ///     let high = try testCase.draw(.int(in: low...100))
    ///     return (low, high)
    /// }
    /// ```
    ///
    /// - Parameter generate: A function that produces a value using only draws from the test case it
    ///   receives as its source of randomness.
    public init(_ generate: @escaping @Sendable (TestCase) throws -> Value) {
        self.init(label: Label.custom, generate)
    }

    /// Returns a generator that transforms the values of this generator.
    ///
    /// An implicit member chain such as `.int().map { … }` looks up `int()` on the contextual type,
    /// so it only compiles when the transformed values have the same type. Where the context expects
    /// another type, write the base type out, `Generator.int().map { … }`, or use
    /// ``map(_:_:)``.
    ///
    /// - Parameter transform: A function applied to every generated value.
    /// - Returns: A generator of the transformed values.
    public func map<NewValue>(
        _ transform: @escaping @Sendable (Value) -> NewValue
    ) -> Generator<NewValue> {
        Generator<NewValue>(label: Label.mix(label, Label.map)) { testCase in
            transform(try generate(testCase))
        }
    }

    /// Returns a generator that uses each value of this generator to choose the generator to draw
    /// the final value from.
    ///
    /// - Parameter transform: A function that returns the generator to continue with.
    /// - Returns: A generator of the values of the generators returned by `transform`.
    public func flatMap<NewValue>(
        _ transform: @escaping @Sendable (Value) -> Generator<NewValue>
    ) -> Generator<NewValue> {
        Generator<NewValue>(label: Label.mix(label, Label.flatMap)) { testCase in
            try testCase.draw(transform(try testCase.draw(self)))
        }
    }

    /// Returns a generator that only produces the values of this generator that satisfy a predicate.
    ///
    /// A test case is discarded when a few consecutive values fail the predicate, so use a filter
    /// only when most values pass. Otherwise construct acceptable values directly, for example with
    /// ``map(_:)``.
    ///
    /// - Parameter isIncluded: A predicate that returns `true` for acceptable values.
    /// - Returns: A generator of the values for which `isIncluded` returns `true`.
    public func filter(_ isIncluded: @escaping @Sendable (Value) -> Bool) -> Generator<Value> {
        Generator(label: Label.mix(label, Label.filter)) { testCase in
            for _ in 0..<3 {
                if let value = try testCase.draw(self, keepingIf: isIncluded) {
                    return value
                }
            }
            throw testCase.stop(.invalid)
        }
    }

    /// Returns a generator that produces either `nil` or a value of this generator.
    ///
    /// - Returns: A generator of optional values that shrinks towards `nil`.
    public func optional() -> Generator<Value?> {
        Generator<Value?>(label: Label.mix(label, Label.optional)) { testCase in
            try testCase.drawBoolean(probability: 0.9) ? try testCase.draw(self) : nil
        }
    }
}

extension Generator {
    /// A generator that transforms the values of another generator.
    ///
    /// This is the same as `source.map(transform)`, in a form that can start with a dot where the
    /// context expects a generator of another type, such as an argument of `one(of:)`:
    ///
    /// ```swift
    /// enum Command { case push(Int), pop }
    ///
    /// let commands: Generator<Command> = .one(
    ///     of: .map(.int(in: 0...9)) { .push($0) },
    ///     .constant(.pop)
    /// )
    /// ```
    ///
    /// - Parameters:
    ///   - source: The generator whose values to transform.
    ///   - transform: A function applied to every generated value.
    /// - Returns: A generator of the transformed values.
    public static func map<Source>(
        _ source: Generator<Source>,
        _ transform: @escaping @Sendable (Source) -> Value
    ) -> Generator<Value> {
        source.map(transform)
    }

    /// A generator that picks one of the given generators and draws from it.
    ///
    /// - Parameter generators: The alternatives, simplest first. Counterexamples shrink towards
    ///   earlier alternatives.
    /// - Returns: A generator of the values of the alternatives.
    public static func one(of generators: Generator<Value>...) -> Generator<Value> {
        one(of: generators)
    }

    /// A generator that picks one of the given generators and draws from it.
    ///
    /// - Parameter generators: The alternatives, simplest first. Counterexamples shrink towards
    ///   earlier alternatives. Must not be empty.
    /// - Returns: A generator of the values of the alternatives.
    public static func one(of generators: [Generator<Value>]) -> Generator<Value> {
        precondition(!generators.isEmpty, "one(of:) requires at least one generator")
        let constraints = IntegerConstraints(min: 0, max: Int128(generators.count - 1))
        return Generator(label: Label.oneOf) { testCase in
            let index = Int(try testCase.drawInteger(constraints))
            return try testCase.draw(generators[index])
        }
    }

    /// A generator that picks one of the given generators with a probability proportional to its
    /// weight and draws from it.
    ///
    /// - Parameter alternatives: The weighted alternatives, simplest first. Weights must not be
    ///   negative and at least one must be positive.
    /// - Returns: A generator of the values of the alternatives.
    public static func weighted(
        _ alternatives: (weight: Int, generator: Generator<Value>)...
    ) -> Generator<Value> {
        let alternatives = alternatives.filter { $0.weight != 0 }
        precondition(
            alternatives.allSatisfy { $0.weight > 0 }, "weighted requires non-negative weights")
        precondition(!alternatives.isEmpty, "weighted requires at least one positive weight")
        let generators = alternatives.map(\.generator)
        var limits: [Int128] = []
        var total: Int128 = 0
        for alternative in alternatives {
            total += Int128(alternative.weight)
            limits.append(total)
        }
        let constraints = IntegerConstraints(min: 0, max: total - 1)
        return Generator(label: Label.weighted) { [limits] testCase in
            let ticket = try testCase.drawInteger(constraints)
            let index = limits.firstIndex { ticket < $0 } ?? limits.count - 1
            return try testCase.draw(generators[index])
        }
    }
}

extension Generator where Value: Sendable {
    /// A generator that always produces the same value.
    ///
    /// - Parameter value: The value to produce.
    /// - Returns: A generator of `value`.
    public static func constant(_ value: Value) -> Generator<Value> {
        Generator(label: Label.constant) { _ in value }
    }

    /// A generator that picks an element of a collection.
    ///
    /// - Parameter elements: The elements to pick from, simplest first. Must not be empty.
    /// - Returns: A generator of the elements of the collection that shrinks towards its first
    ///   element.
    public static func element(of elements: some Collection<Value> & Sendable) -> Generator<Value> {
        precondition(!elements.isEmpty, "element(of:) requires a non-empty collection")
        let constraints = IntegerConstraints(min: 0, max: Int128(elements.count - 1))
        return Generator(label: Label.element) { testCase in
            let offset = Int(try testCase.drawInteger(constraints))
            return elements[elements.index(elements.startIndex, offsetBy: offset)]
        }
    }
}

extension Generator {
    /// A generator of tuples that draws one value from each of the given generators.
    ///
    /// - Parameter generators: The generators of the tuple's elements.
    /// - Returns: A generator of tuples of the generated values.
    public static func zip<each Element>(
        _ generators: repeat Generator<each Element>
    ) -> Generator<Value> where Value == (repeat each Element) {
        Generator(label: Label.zip) { testCase in
            (repeat try testCase.draw(each generators))
        }
    }
}
