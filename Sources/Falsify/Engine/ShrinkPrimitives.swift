// The minimizers below keep their state in classes on purpose. Writing them as functions with
// nested `async` helper functions that capture local variables crashes at run time when compiled
// with Swift 6.4. For the same reason none of them handles 128-bit integers: unoptimized `async`
// functions that take or capture them crash as well.

/// Finds a large `n` for which `predicate(n)` holds, assuming it holds for `0`.
///
/// The predicate is expected to be roughly monotonic: true up to some point and false after it. The
/// search probes linearly at first, then exponentially, then bisects, so it needs a number of calls
/// logarithmic in the result.
@discardableResult
func findInteger(_ predicate: (UInt64) async -> Bool) async -> UInt64 {
    for candidate: UInt64 in 1...4 {
        if !(await predicate(candidate)) {
            return candidate - 1
        }
    }
    var low: UInt64 = 4
    var high: UInt64 = 8
    while await predicate(high) {
        low = high
        let (doubled, overflow) = high.multipliedReportingOverflow(by: 2)
        if overflow {
            if await predicate(.max) {
                return .max
            }
            high = .max
            break
        }
        high = doubled
    }
    while low + 1 < high {
        let middle = low + (high - low) / 2
        if await predicate(middle) {
            low = middle
        } else {
            high = middle
        }
    }
    return low
}

/// Minimizes a non-negative integer subject to a test.
final class IntegerMinimizer {
    private(set) var current: UInt64
    private let size: UInt64
    private let test: (UInt64) async -> Bool

    /// - Parameters:
    ///   - initial: A value for which the test is known to hold.
    ///   - test: Returns whether a smaller candidate is acceptable.
    init(_ initial: UInt64, test: @escaping (UInt64) async -> Bool) {
        self.current = initial
        self.size = UInt64(initial.bitWidth - initial.leadingZeroBitCount)
        self.test = test
    }

    /// Minimizes `initial` and returns the smallest acceptable value found.
    @discardableResult
    static func minimize(
        _ initial: UInt64,
        test: @escaping (UInt64) async -> Bool
    ) async -> UInt64 {
        let minimizer = IntegerMinimizer(initial, test: test)
        await minimizer.run()
        return minimizer.current
    }

    private func consider(_ candidate: UInt64) async -> Bool {
        if candidate == current {
            return true
        }
        if candidate > current {
            return false
        }
        if await test(candidate) {
            current = candidate
            return true
        }
        return false
    }

    func run() async {
        for candidate: UInt64 in 0...1 {
            if await consider(candidate) {
                return
            }
        }

        await clearHighBits()
        if size > 8 {
            _ = await consider(current >> (size - 8))
            _ = await consider(current & 0xFF)
        }
        if current == 2 {
            return
        }

        var previous: UInt64
        repeat {
            previous = current
            await shiftRight()
            await subtractMultiples(of: 2)
            await subtractMultiples(of: 1)
        } while current != previous
    }

    private func clearHighBits() async {
        let base = current
        let size = self.size
        await findInteger { count in
            guard count < size else { return false }
            let mask = (UInt64(1) << (size - count)) - 1
            return await self.consider(base & mask)
        }
    }

    private func shiftRight() async {
        let base = current
        let size = self.size
        await findInteger { count in
            guard count <= size else { return false }
            return await self.consider(base >> count)
        }
    }

    private func subtractMultiples(of step: UInt64) async {
        let base = current
        await findInteger { count in
            let (delta, overflow) = count.multipliedReportingOverflow(by: step)
            guard !overflow, delta <= base else { return false }
            return await self.consider(base - delta)
        }
    }
}

/// Minimizes a sequence whose elements are positions in a shrink order.
///
/// Shorter sequences are simpler; sequences of equal length compare element by element.
final class SequenceMinimizer {
    private(set) var current: [UInt32]
    private let minCount: Int
    private let test: ([UInt32]) async -> Bool

    /// - Parameters:
    ///   - initial: A sequence for which the test is known to hold.
    ///   - minCount: The smallest acceptable length.
    ///   - test: Returns whether a simpler candidate is acceptable.
    init(_ initial: [UInt32], minCount: Int, test: @escaping ([UInt32]) async -> Bool) {
        self.current = initial
        self.minCount = minCount
        self.test = test
    }

    private func consider(_ candidate: [UInt32]) async -> Bool {
        if candidate == current {
            return true
        }
        guard candidate.count >= minCount else { return false }
        let isSimpler =
            candidate.count < current.count
            || (candidate.count == current.count && candidate.lexicographicallyPrecedes(current))
        guard isSimpler else { return false }
        if await test(candidate) {
            current = candidate
            return true
        }
        return false
    }

    func run() async {
        if await consider(Array(repeating: 0, count: minCount)) {
            return
        }

        // Delete runs of elements, then single elements, from the back.
        for size in [8, 4, 2, 1] {
            var start = current.count - size
            while start >= 0 {
                if start + size <= current.count {
                    var candidate = current
                    candidate.removeSubrange(start..<(start + size))
                    _ = await consider(candidate)
                }
                start -= size
            }
        }

        _ = await consider(current.sorted())

        var index = 0
        while index < current.count {
            let position = index
            await IntegerMinimizer.minimize(UInt64(current[position])) { value in
                guard position < self.current.count else { return false }
                var candidate = self.current
                candidate[position] = UInt32(value)
                return await self.consider(candidate)
            }
            index += 1
        }
    }
}

/// Minimizes a floating-point value in the order defined by `FloatOrdering`.
final class FloatMinimizer {
    private(set) var current: Double
    private let test: (Double) async -> Bool

    /// - Parameters:
    ///   - initial: A value for which the test is known to hold.
    ///   - test: Returns whether a simpler candidate is acceptable.
    init(_ initial: Double, test: @escaping (Double) async -> Bool) {
        self.current = initial
        self.test = test
    }

    private func consider(_ candidate: Double) async -> Bool {
        if candidate.bitPattern == current.bitPattern {
            return true
        }
        guard FloatOrdering.isSimpler(candidate, than: current) else {
            return false
        }
        if await test(candidate) {
            current = candidate
            return true
        }
        return false
    }

    /// Considers a candidate magnitude, keeping the sign of the current value.
    private func considerMagnitude(_ candidate: Double) async -> Bool {
        guard candidate >= 0 else { return false }
        return await consider(current.sign == .minus ? -candidate : candidate)
    }

    /// Minimizes a value that has no fractional part.
    private func minimizeAsInteger() async {
        guard current.magnitude < 0x1p64 else {
            // Too large to convert. Among values with the same exponent, smaller significands are
            // simpler.
            let bits = current.magnitude.bitPattern
            let significandMask: UInt64 = (1 << 52) - 1
            let exponentBits = bits & ~significandMask
            await IntegerMinimizer.minimize(bits & significandMask) { candidate in
                await self.considerMagnitude(Double(bitPattern: exponentBits | candidate))
            }
            return
        }
        await IntegerMinimizer.minimize(UInt64(current.magnitude)) { candidate in
            await self.considerMagnitude(Double(candidate))
        }
    }

    func run() async {
        // Escape from the values that are hardest to work with.
        for candidate in [Double.greatestFiniteMagnitude, .infinity, .nan] {
            _ = await consider(candidate)
        }
        if current.sign == .minus {
            _ = await consider(-current)
        }
        guard current.isFinite else { return }

        // Too large for the integer arithmetic below: halve until it fits.
        if current.magnitude >= 0x1p64 {
            let base = current.magnitude
            await findInteger { count in
                guard count <= 1000 else { return false }
                let scale = Double(sign: .plus, exponent: -Int(count), significand: 1)
                return await self.considerMagnitude(base * scale)
            }
        }
        // Every value this large is integral. Shrink it like an integer.
        if current.magnitude >= 0x1p53 {
            await minimizeAsInteger()
            return
        }

        // Drop fractional bits, fewest remaining bits first.
        for bits in 0..<10 {
            let scale = Double(1 << bits)
            _ = await considerMagnitude((current.magnitude * scale).rounded(.down) / scale)
            _ = await considerMagnitude((current.magnitude * scale).rounded(.up) / scale)
        }
        if await considerMagnitude(current.magnitude.rounded(.towardZero)) {
            await minimizeAsInteger()
            return
        }

        // Keep the fraction and shrink the integral part.
        let whole = current.magnitude.rounded(.towardZero)
        let fraction = current.magnitude - whole
        await IntegerMinimizer.minimize(UInt64(whole)) { candidate in
            await self.considerMagnitude(Double(candidate) + fraction)
        }
    }
}
