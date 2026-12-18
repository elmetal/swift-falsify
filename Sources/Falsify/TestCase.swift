/// The reason a test case stopped before the property finished.
enum Interrupt: Error {
    /// The test case needed more choices than it was allowed to make.
    case overrun
    /// The test case did not satisfy an assumption or a filter.
    case invalid
}

/// A region of the choice sequence produced by one generator.
struct Span: Sendable {
    var label: UInt64
    var start: Int
    var end: Int
    var depth: Int
    /// Whether the generated value was thrown away, for example by a filter.
    var isDiscarded = false
}

/// A single run of a property, and the source of all values generated during it.
///
/// A property that takes a `TestCase` can draw values at any point, including values that depend on
/// earlier draws:
///
/// ```swift
/// await falsify { testCase in
///     let count = try testCase.draw(.int(in: 0...10))
///     let items = try testCase.draw(.array(of: .int(), count: count))
///     #expect(items.count == count)
/// }
/// ```
///
/// Values drawn this way shrink exactly like values produced by generators passed to `falsify`.
///
/// A test case is limited in size: the numbers, Booleans, string scalars and bytes drawn during one
/// run of a property may add up to about 8,000. A test case that needs more is discarded, and a
/// property whose test cases are mostly too large is reported as such.
///
/// A test case belongs to the property invocation that received it. Do not store it or use it from
/// concurrently running tasks.
public final class TestCase {
    /// What to do when the property draws beyond the choices being replayed.
    enum Extension {
        /// Stop the test case.
        case none
        /// Continue with the simplest choice every time.
        case simplest
        /// Continue with random choices.
        case random(seed: UInt64)
    }

    /// The largest total cost of the choices of one test case.
    static let maxCost = 8 * 1024

    private let prefix: [Choice]
    private let extends: Extension
    private var generator: Xoshiro256
    private var cost = 0
    private var openSpans: [Int] = []
    private var isFrozen = false

    private(set) var nodes: [ChoiceNode] = []
    private(set) var spans: [Span] = []
    private(set) var interrupt: Interrupt?
    /// Descriptions of the values drawn directly by the property, if recording was requested.
    private(set) var draws: [String]?

    init(prefix: [Choice] = [], extends: Extension, recordsDraws: Bool = false) {
        self.prefix = prefix
        self.extends = extends
        if case .random(let seed) = extends {
            self.generator = Xoshiro256(seed: seed)
        } else {
            self.generator = Xoshiro256(seed: 0)
        }
        self.draws = recordsDraws ? [] : nil
    }

    // MARK: - Public interface

    /// Draws a value from a generator.
    ///
    /// - Parameter generator: The generator to draw from.
    /// - Returns: The generated value.
    /// - Throws: An error that ends the test case when no acceptable value can be produced. Let it
    ///   propagate out of the property.
    public func draw<Value>(_ generator: Generator<Value>) throws -> Value {
        let depth = openSpans.count
        startSpan(label: generator.label)
        do {
            let value = try generator.generate(self)
            closeSpans(downTo: depth)
            if depth == 0 {
                draws?.append(String(reflecting: value))
            }
            return value
        } catch {
            closeSpans(downTo: depth)
            throw error
        }
    }

    /// Discards the test case unless a condition holds.
    ///
    /// Use assumptions sparingly: a property whose assumptions rarely hold is tested on few examples.
    ///
    /// - Parameter condition: The condition the test case must satisfy.
    /// - Throws: An error that ends the test case when the condition is `false`. Let it propagate out
    ///   of the property.
    public func assume(_ condition: Bool) throws {
        if !condition {
            throw stop(.invalid)
        }
    }

    // MARK: - Primitive draws

    func drawInteger(_ constraints: IntegerConstraints) throws -> Int128 {
        guard case .integer(let value) = try drawChoice(.integer(constraints)) else {
            preconditionFailure("Drew a choice of the wrong kind")
        }
        return value.value
    }

    func drawBoolean(probability: Double = 0.5, forced: Bool? = nil) throws -> Bool {
        let choice = try drawChoice(
            .boolean(probability: probability), forced: forced.map(Choice.boolean))
        guard case .boolean(let value) = choice else {
            preconditionFailure("Drew a choice of the wrong kind")
        }
        return value
    }

    func drawFloat(_ constraints: FloatConstraints) throws -> Double {
        guard case .float(let bits) = try drawChoice(.float(constraints)) else {
            preconditionFailure("Drew a choice of the wrong kind")
        }
        return Double(bitPattern: bits)
    }

    func drawString(_ constraints: StringConstraints) throws -> [Unicode.Scalar] {
        guard case .string(let scalars) = try drawChoice(.string(constraints)) else {
            preconditionFailure("Drew a choice of the wrong kind")
        }
        return scalars
    }

    func drawBytes(_ constraints: BytesConstraints) throws -> [UInt8] {
        guard case .bytes(let bytes) = try drawChoice(.bytes(constraints)) else {
            preconditionFailure("Drew a choice of the wrong kind")
        }
        return bytes
    }

    private func drawChoice(_ constraints: Constraints, forced: Choice? = nil) throws -> Choice {
        if let interrupt {
            throw interrupt
        }
        if isFrozen {
            throw stop(.overrun)
        }

        let index = nodes.count
        let value: Choice
        if let forced {
            value = forced
        } else if index < prefix.count {
            // A choice that no longer fits, because earlier choices changed what is drawn here, is
            // replaced by the simplest one so that the replay stays as simple as possible.
            let recorded = prefix[index]
            value = constraints.permits(recorded) ? recorded : constraints.simplest
        } else {
            switch extends {
            case .none:
                throw stop(.overrun)
            case .simplest:
                value = constraints.simplest
            case .random:
                value = constraints.random(using: &generator)
            }
        }

        cost += value.cost
        if cost > Self.maxCost {
            throw stop(.overrun)
        }
        nodes.append(ChoiceNode(value: value, constraints: constraints, wasForced: forced != nil))
        return value
    }

    // MARK: - Spans

    func startSpan(label: UInt64) {
        openSpans.append(spans.count)
        spans.append(
            Span(label: label, start: nodes.count, end: nodes.count, depth: openSpans.count - 1))
    }

    /// Closes the innermost open span.
    func stopSpan(discard: Bool = false, relabel: UInt64? = nil) {
        guard let index = openSpans.popLast() else { return }
        spans[index].end = nodes.count
        spans[index].isDiscarded = discard
        if let relabel {
            spans[index].label = relabel
        }
    }

    /// Closes open spans until only `depth` remain open.
    func closeSpans(downTo depth: Int, discardOutermost: Bool = false) {
        while openSpans.count > depth {
            // Only the outermost of the closed spans carries the discard flag; it covers the rest.
            stopSpan(discard: discardOutermost && openSpans.count == depth + 1)
        }
    }

    /// Draws a value and marks its span as discarded when it fails the predicate.
    func draw<Value>(_ generator: Generator<Value>, keepingIf isIncluded: (Value) -> Bool) throws
        -> Value?
    {
        let depth = openSpans.count
        startSpan(label: generator.label)
        do {
            let value = try generator.generate(self)
            let isKept = isIncluded(value)
            closeSpans(downTo: depth, discardOutermost: !isKept)
            return isKept ? value : nil
        } catch {
            closeSpans(downTo: depth)
            throw error
        }
    }

    // MARK: - Lifecycle

    /// Records why the test case stops and returns the error to throw.
    @discardableResult
    func stop(_ reason: Interrupt) -> Interrupt {
        if let interrupt {
            return interrupt
        }
        interrupt = reason
        return reason
    }

    /// Ends the test case: no further values can be drawn from it.
    func freeze() {
        isFrozen = true
        closeSpans(downTo: 0)
    }
}

/// Discards the current test case unless a condition holds.
///
/// Call this from inside a property to skip inputs the property does not apply to:
///
/// ```swift
/// await falsify(.int(in: -100...100), .int(in: -100...100)) { dividend, divisor in
///     try assume(divisor != 0)
///     #expect((dividend / divisor) * divisor + dividend % divisor == dividend)
/// }
/// ```
///
/// Use assumptions sparingly: a property whose assumptions rarely hold is tested on few examples.
/// Prefer generators that only produce acceptable values.
///
/// - Parameter condition: The condition the test case must satisfy.
/// - Throws: An error that ends the test case when the condition is `false`. Let it propagate out of
///   the property.
public func assume(_ condition: Bool) throws {
    if !condition {
        throw Interrupt.invalid
    }
}
