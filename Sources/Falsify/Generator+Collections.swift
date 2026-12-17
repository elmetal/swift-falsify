/// Draws a variable number of elements, recording each one in its own span so that the shrinker can
/// delete elements individually.
///
/// Before every element a Boolean choice decides whether to continue, which keeps the remaining
/// choices aligned when an element and its Boolean are removed together.
struct Repetition {
    private let testCase: TestCase
    private let minCount: Int
    private let maxCount: Int
    private let continueProbability: Double
    private var count = 0
    private var rejections = 0
    private var isElementOpen = false
    private var wasRejected = false
    private var mustStop = false

    init(_ testCase: TestCase, min minCount: Int, max maxCount: Int) {
        self.testCase = testCase
        self.minCount = minCount
        self.maxCount = maxCount
        self.continueProbability = Constraints.continueProbability(min: minCount, max: maxCount)
    }

    /// Whether another element should be drawn.
    mutating func more() throws -> Bool {
        if isElementOpen {
            testCase.stopSpan(discard: wasRejected)
            isElementOpen = false
        }
        wasRejected = false

        testCase.startSpan(label: Label.repetitionElement)
        let shouldContinue: Bool
        if minCount == maxCount {
            // The size is fixed, so there is nothing to decide.
            shouldContinue = count < minCount
        } else {
            var forced: Bool?
            if mustStop {
                forced = false
            } else if count < minCount {
                forced = true
            } else if count >= maxCount {
                forced = false
            }
            shouldContinue = try testCase.drawBoolean(
                probability: continueProbability, forced: forced)
        }

        if shouldContinue {
            count += 1
            isElementOpen = true
            return true
        }
        testCase.stopSpan(relabel: Label.repetitionStop)
        return false
    }

    /// Reports that the element just drawn cannot be used, for example because it is a duplicate.
    mutating func reject() throws {
        count -= 1
        rejections += 1
        wasRejected = true
        if rejections > max(3, 2 * count) {
            if count < minCount {
                throw testCase.stop(.invalid)
            }
            mustStop = true
        }
    }

    /// The inclusive size bounds described by a range expression.
    static func bounds(_ range: some RangeExpression<Int>) -> (min: Int, max: Int) {
        let resolved = range.relative(to: 0..<Int.max)
        precondition(
            resolved.lowerBound >= 0 && !resolved.isEmpty,
            "A count range must contain at least one non-negative count")
        return (resolved.lowerBound, resolved.upperBound - 1)
    }
}

extension Generator {
    /// A generator of arrays.
    ///
    /// Arrays shrink by losing elements and by shrinking the elements that remain.
    ///
    /// - Parameters:
    ///   - element: The generator of the array's elements.
    ///   - count: The acceptable number of elements, such as `1...`, `..<10` or `2...5`.
    /// - Returns: A generator of arrays whose size is in `count`.
    public static func array<Element>(
        of element: Generator<Element>,
        count: some RangeExpression<Int> = 0...
    ) -> Generator<Value> where Value == [Element] {
        let (minCount, maxCount) = Repetition.bounds(count)
        return Generator(label: Label.mix(Label.array, element.label)) { testCase in
            var repetition = Repetition(testCase, min: minCount, max: maxCount)
            var result: [Element] = []
            while try repetition.more() {
                result.append(try testCase.draw(element))
            }
            return result
        }
    }

    /// A generator of arrays with a fixed number of elements.
    ///
    /// - Parameters:
    ///   - element: The generator of the array's elements.
    ///   - count: The number of elements.
    /// - Returns: A generator of arrays with exactly `count` elements.
    public static func array<Element>(
        of element: Generator<Element>,
        count: Int
    ) -> Generator<Value> where Value == [Element] {
        array(of: element, count: count...count)
    }

    /// A generator of sets.
    ///
    /// Sets shrink by losing elements and by shrinking the elements that remain.
    ///
    /// - Parameters:
    ///   - element: The generator of the set's elements. It must be able to produce at least as
    ///     many distinct values as the smallest acceptable count.
    ///   - count: The acceptable number of elements, such as `1...`, `..<10` or `2...5`.
    /// - Returns: A generator of sets whose size is in `count`.
    public static func set<Element: SendableMetatype>(
        of element: Generator<Element>,
        count: some RangeExpression<Int> = 0...
    ) -> Generator<Value> where Value == Set<Element> {
        let (minCount, maxCount) = Repetition.bounds(count)
        return Generator(label: Label.mix(Label.set, element.label)) { testCase in
            var repetition = Repetition(testCase, min: minCount, max: maxCount)
            var result: Set<Element> = []
            while try repetition.more() {
                if !result.insert(try testCase.draw(element)).inserted {
                    try repetition.reject()
                }
            }
            return result
        }
    }

    /// A generator of sets with a fixed number of elements.
    ///
    /// - Parameters:
    ///   - element: The generator of the set's elements. It must be able to produce at least
    ///     `count` distinct values.
    ///   - count: The number of elements.
    /// - Returns: A generator of sets with exactly `count` elements.
    public static func set<Element: SendableMetatype>(
        of element: Generator<Element>,
        count: Int
    ) -> Generator<Value> where Value == Set<Element> {
        set(of: element, count: count...count)
    }

    /// A generator of dictionaries.
    ///
    /// Dictionaries shrink by losing entries and by shrinking the entries that remain.
    ///
    /// - Parameters:
    ///   - keys: The generator of the dictionary's keys. It must be able to produce at least as many
    ///     distinct values as the smallest acceptable count.
    ///   - values: The generator of the dictionary's values.
    ///   - count: The acceptable number of entries, such as `1...`, `..<10` or `2...5`.
    /// - Returns: A generator of dictionaries whose size is in `count`.
    public static func dictionary<Key: SendableMetatype, Element>(
        keys: Generator<Key>,
        values: Generator<Element>,
        count: some RangeExpression<Int> = 0...
    ) -> Generator<Value> where Value == [Key: Element] {
        let (minCount, maxCount) = Repetition.bounds(count)
        let label = Label.mix(Label.dictionary, Label.mix(keys.label, values.label))
        return Generator(label: label) { testCase in
            var repetition = Repetition(testCase, min: minCount, max: maxCount)
            var result: [Key: Element] = [:]
            while try repetition.more() {
                let key = try testCase.draw(keys)
                if result[key] == nil {
                    result[key] = try testCase.draw(values)
                } else {
                    try repetition.reject()
                }
            }
            return result
        }
    }
}

extension Generator {
    /// A generator of dictionaries with a fixed number of entries.
    ///
    /// - Parameters:
    ///   - keys: The generator of the dictionary's keys. It must be able to produce at least
    ///     `count` distinct values.
    ///   - values: The generator of the dictionary's values.
    ///   - count: The number of entries.
    /// - Returns: A generator of dictionaries with exactly `count` entries.
    public static func dictionary<Key: SendableMetatype, Element>(
        keys: Generator<Key>,
        values: Generator<Element>,
        count: Int
    ) -> Generator<Value> where Value == [Key: Element] {
        dictionary(keys: keys, values: values, count: count...count)
    }
}

extension Generator where Value == [UInt8] {
    /// A generator of byte sequences.
    ///
    /// Byte sequences shrink towards shorter sequences of smaller bytes. Compared to an array of
    /// integers, a byte sequence is drawn as a single choice, which makes long sequences cheaper.
    ///
    /// - Parameter count: The acceptable number of bytes, such as `1...`, `..<10` or `2...5`.
    /// - Returns: A generator of byte arrays whose size is in `count`.
    public static func bytes(count: some RangeExpression<Int> = 0...) -> Generator<[UInt8]> {
        let (minCount, maxCount) = Repetition.bounds(count)
        let constraints = BytesConstraints(minSize: minCount, maxSize: maxCount)
        return Generator(label: Label.bytes) { testCase in
            try testCase.drawBytes(constraints)
        }
    }

    /// A generator of byte sequences with a fixed number of bytes.
    ///
    /// - Parameter count: The number of bytes.
    /// - Returns: A generator of byte arrays with exactly `count` bytes.
    public static func bytes(count: Int) -> Generator<[UInt8]> {
        bytes(count: count...count)
    }
}
