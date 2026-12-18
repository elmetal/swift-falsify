import Testing

@testable import Falsify

@Suite struct GeneratorTests {
    private let settings = Settings(maxExamples: 300)

    @Test func integersStayInRange() async {
        await falsify(
            .int(in: -5...5), .int(in: 10..<20), Generator<UInt8>.integer(in: 250...255),
            Generator<Int64>.integer(), Generator<UInt64>.integer(in: (.max - 3)...(.max)),
            settings: settings
        ) { small, halfOpen, byte, _, large in
            #expect((-5...5).contains(small))
            #expect((10..<20).contains(halfOpen))
            #expect(byte >= 250)
            #expect(large >= .max - 3)
        }
    }

    @Test func integersCoverBoundaries() async {
        var seen: Set<Int> = []
        var sawLarge = false
        await falsify(.int(in: 0...3), .int(), settings: settings) { small, any in
            seen.insert(small)
            sawLarge = sawLarge || any.magnitude > 1 << 40
        }
        #expect(seen == [0, 1, 2, 3])
        #expect(sawLarge)
    }

    @Test func floatingPointValuesStayInRange() async {
        await falsify(
            .double(in: -1.5...2.5), .double(in: 0...Double.infinity),
            .double(allowNaN: false, allowInfinity: false), .float(in: 0.1...0.2),
            settings: settings
        ) { bounded, positive, finite, float in
            #expect((-1.5...2.5).contains(bounded))
            #expect(positive >= 0)
            #expect(positive.sign == .plus)
            #expect(finite.isFinite)
            #expect((Float(0.1)...Float(0.2)).contains(float))
        }
    }

    @Test func floatingPointValuesCoverSpecialValues() async {
        var sawNaN = false
        var sawInfinity = false
        var sawFraction = false
        await falsify(.double(), settings: Settings(maxExamples: 1000, seed: 5)) { double in
            sawNaN = sawNaN || double.isNaN
            sawInfinity = sawInfinity || double.isInfinite
            sawFraction = sawFraction || (double.isFinite && double != double.rounded())
        }
        #expect(sawNaN)
        #expect(sawInfinity)
        #expect(sawFraction)
    }

    @Test func collectionsRespectCounts() async {
        await falsify(
            .array(of: .bool(), count: 2...4), .array(of: .int(), count: 3),
            .set(of: .int(in: 0...9), count: 5...), .bytes(count: ..<4),
            .dictionary(keys: .int(in: 0...20), values: .bool(), count: 1...3),
            settings: settings
        ) { ranged, exact, set, bytes, dictionary in
            #expect((2...4).contains(ranged.count))
            #expect(exact.count == 3)
            #expect((5...10).contains(set.count))
            #expect(bytes.count < 4)
            #expect((1...3).contains(dictionary.count))
        }
    }

    @Test func collectionsVaryInSize() async {
        var sizes: Set<Int> = []
        await falsify(.array(of: .int()), settings: settings) { numbers in
            sizes.insert(numbers.count)
        }
        #expect(sizes.contains(0))
        #expect(sizes.count > 5)
    }

    @Test func impossibleUniquenessDiscardsTestCases() async {
        let engine = Engine(
            settings: Settings(maxExamples: 10), sourceLocation: #_sourceLocation
        ) { testCase in
            _ = try testCase.draw(.set(of: .int(in: 0...2), count: 5))
        }
        let result = await engine.search()
        #expect(result.validCount == 0)
        #expect(result.counterexample == nil)
    }

    @Test func textRespectsAlphabetAndCount() async {
        let vowels = Alphabet(charactersIn: "aeiou")
        await falsify(
            .string(of: vowels, count: 1...8), .string(of: .printableASCII, count: 4),
            .character(in: .asciiDigits), .unicodeScalar(in: Alphabet("α"..."ω")), .string(),
            settings: settings
        ) { word, fixed, digit, greek, any in
            #expect((1...8).contains(word.unicodeScalars.count))
            #expect(word.unicodeScalars.allSatisfy(vowels.contains))
            #expect(fixed.unicodeScalars.count == 4)
            #expect(fixed.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) })
            #expect(digit.isNumber)
            #expect(("α"..."ω").contains(greek))
            #expect(String(decoding: Array(any.utf8), as: UTF8.self) == any)
        }
    }

    @Test func combinatorsCompose() async {
        let point = Generator.zip(.int(in: 0...9), .bool(), .element(of: ["x", "y"]))
        let biased = Generator.weighted(
            (3, .constant(1)), (1, .int(in: 10...20)), (0, .constant(-1)))
        let even = Generator.int(in: 0...100).map { $0 * 2 }.filter { $0 != 4 }
        let sortedPair = Generator<(Int, Int)> { testCase in
            let low = try testCase.draw(.int(in: 0...100))
            let high = try testCase.draw(.int(in: low...100))
            return (low, high)
        }
        var sawNil = false
        var sawSome = false
        await falsify(
            point, biased, even, sortedPair, Generator.int().optional(), settings: settings
        ) {
            point, biased, even, pair, optional in
            #expect((0...9).contains(point.0))
            #expect(["x", "y"].contains(point.2))
            #expect(biased == 1 || (10...20).contains(biased))
            #expect(even.isMultiple(of: 2) && even != 4)
            #expect(pair.0 <= pair.1)
            sawNil = sawNil || optional == nil
            sawSome = sawSome || optional != nil
        }
        #expect(sawNil)
        #expect(sawSome)
    }

    @Test func oneOfUsesEveryAlternative() async {
        var seen: Set<Int> = []
        await falsify(.one(of: .constant(1), .constant(2), .constant(3)), settings: settings) {
            number in
            seen.insert(number)
        }
        #expect(seen == [1, 2, 3])
    }

    @Test func staticMapStartsAnImplicitMemberChain() async {
        enum Command: Hashable, Sendable {
            case push(Int)
            case pop
        }
        let commands: Generator<Command> = .one(
            of: .map(.int(in: 0...1)) { .push($0) },
            .constant(.pop)
        )
        var seen: Set<Command> = []
        await falsify(commands, settings: settings) { command in
            seen.insert(command)
        }
        #expect(seen == [.push(0), .push(1), .pop])
    }
}
