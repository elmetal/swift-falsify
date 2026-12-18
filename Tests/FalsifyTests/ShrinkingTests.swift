import Testing

@testable import Falsify

private struct Falsified: Error {}

/// Searches for a value that satisfies the predicate and returns the simplest one found.
private func counterexample<A>(
    _ generator: Generator<A>,
    seed: UInt64 = 1,
    failsWhen predicate: @escaping (A) -> Bool
) async -> A? {
    let engine = Engine(settings: Settings(seed: seed), sourceLocation: #_sourceLocation) {
        testCase in
        if predicate(try testCase.draw(generator)) {
            throw Falsified()
        }
    }
    guard let counterexample = await engine.search().counterexample else {
        return nil
    }
    return try? TestCase(prefix: counterexample.choices, extends: .none).draw(generator)
}

@Suite struct ShrinkingTests {
    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func integerShrinksToBoundary(seed: UInt64) async {
        #expect(await counterexample(.int(), seed: seed) { $0 >= 1000 } == 1000)
        #expect(await counterexample(.int(), seed: seed) { $0 <= -1000 } == -1000)
        #expect(await counterexample(.int(in: 5...500), seed: seed) { _ in true } == 5)
        #expect(await counterexample(.int(in: -500 ... -5), seed: seed) { _ in true } == -5)
    }

    @Test func positiveIsSimplerThanNegative() async {
        #expect(await counterexample(.int()) { $0.magnitude >= 10 } == 10)
    }

    @Test func unsignedIntegerShrinks() async {
        #expect(await counterexample(Generator<UInt8>.integer()) { $0 >= 200 } == 200)
        #expect(await counterexample(Generator<UInt64>.integer()) { $0 > 1 << 40 } == (1 << 40) + 1)
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func arrayShrinksToSingleElement(seed: UInt64) async {
        let result = await counterexample(.array(of: .int()), seed: seed) { numbers in
            numbers.contains { $0 >= 10 }
        }
        #expect(result == [10])
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func arrayShrinksToDistinctElements(seed: UInt64) async {
        let result = await counterexample(.array(of: .int()), seed: seed) { numbers in
            Set(numbers).count >= 3
        }
        #expect(result == [0, 1, -1])
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func arrayShrinksToMinimalLength(seed: UInt64) async {
        let result = await counterexample(.array(of: .int(in: 0...1000)), seed: seed) { numbers in
            numbers.count >= 5
        }
        #expect(result == [0, 0, 0, 0, 0])
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func sumShrinksByRedistribution(seed: UInt64) async {
        let pair = Generator.zip(.int(in: 0...1000), .int(in: 0...1000))
        let result = await counterexample(pair, seed: seed) { $0.0 + $0.1 >= 100 }
        #expect(result?.0 == 0)
        #expect(result?.1 == 100)
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func equalValuesShrinkTogether(seed: UInt64) async {
        // Random search rarely draws equal values, so construct them.
        let pair = Generator.int(in: 0...100_000).flatMap { first in
            Generator.one(of: .constant(first), .int(in: 0...100_000)).map { (first, $0) }
        }
        let result = await counterexample(pair, seed: seed) { $0.0 == $0.1 && $0.0 >= 50 }
        #expect(result?.0 == 50)
        #expect(result?.1 == 50)
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func dependentLengthShrinks(seed: UInt64) async {
        let generator = Generator.int(in: 0...20).flatMap { count in
            Generator.array(of: .int(in: 0...9), count: count)
        }
        let result = await counterexample(generator, seed: seed) { $0.count >= 3 }
        #expect(result == [0, 0, 0])
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func doubleShrinksToSimpleValue(seed: UInt64) async {
        #expect(await counterexample(.double(in: 0...100), seed: seed) { $0 >= 3.5 } == 4)
        #expect(await counterexample(.double(), seed: seed) { $0.isNaN || abs($0) >= 1e10 } == 1e10)
        #expect(await counterexample(.double(in: 0...1), seed: seed) { $0 > 0 && $0 < 1 } == 0.5)
    }

    /// Without zero or an integer in range, the endpoint a search starts from is not the simplest
    /// value, so it still has to shrink.
    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func doubleShrinksAwayFromNonIntegralEndpoint(seed: UInt64) async {
        #expect(await counterexample(.double(in: 0.3...0.9), seed: seed) { _ in true } == 0.5)
        #expect(await counterexample(.double(in: 1.1...1.9), seed: seed) { _ in true } == 1.5)
        #expect(await counterexample(.double(in: -0.9 ... -0.3), seed: seed) { _ in true } == -0.5)
        #expect(await counterexample(.float(in: 0.3...0.9), seed: seed) { _ in true } == 0.5)
    }

    @Test(arguments: [1, 2, 3, 42, 0xDEAD_BEEF] as [UInt64])
    func stringShrinksToSimplestCharacters(seed: UInt64) async {
        let result = await counterexample(.string(), seed: seed) { $0.unicodeScalars.count >= 3 }
        #expect(result == "000")

        let letters = await counterexample(.string(of: .asciiLetters), seed: seed) { string in
            string.unicodeScalars.contains { $0.properties.isLowercase }
        }
        #expect(letters == "a")
    }

    @Test func bytesShrink() async {
        let result = await counterexample(.bytes()) { bytes in
            bytes.contains { $0 >= 0x80 }
        }
        #expect(result == [0x80])
    }

    @Test func filteredValuesStayFiltered() async {
        let even = Generator.int(in: 0...10_000).filter { $0.isMultiple(of: 2) }
        #expect(await counterexample(even) { $0 >= 101 } == 102)
    }

    @Test func oneOfShrinksTowardsFirstAlternative() async {
        let generator = Generator.one(
            of: .int(in: 100...200), .int(in: 0...50), .int(in: 300...400))
        #expect(await counterexample(generator) { _ in true } == 100)
        #expect(await counterexample(generator) { $0 < 100 } == 0)
    }

    @Test func setAndDictionaryShrink() async {
        let set = await counterexample(.set(of: .int(in: 0...100))) { $0.count >= 3 }
        #expect(set == [0, 1, 2])

        let dictionary = await counterexample(
            .dictionary(keys: .int(in: 0...100), values: .bool())
        ) { $0.values.contains(true) }
        #expect(dictionary == [0: true])
    }

    @Test func optionalShrinksToNil() async {
        #expect(await counterexample(Generator.int().optional()) { _ in true } == .some(nil))
        #expect(await counterexample(Generator.int().optional()) { $0 != nil } == .some(0))
    }

    @Test func drawnValuesShrink() async {
        let engine = Engine(settings: Settings(seed: 7), sourceLocation: #_sourceLocation) {
            testCase in
            let count = try testCase.draw(.int(in: 0...10))
            let numbers = try testCase.draw(.array(of: .int(in: 0...100), count: count))
            if numbers.reduce(0, +) >= 150 {
                throw Falsified()
            }
        }
        let result = await engine.search()
        let replay = TestCase(
            prefix: result.counterexample?.choices ?? [], extends: .none, recordsDraws: true)
        _ = try? replay.draw(.int(in: 0...10))
        _ = try? replay.draw(.array(of: .int(in: 0...100), count: 2))
        #expect(replay.draws == ["2", "[50, 100]"])
    }
}
