import Testing

@testable import Falsify

@Suite struct FloatOrderingTests {
    @Test func simplerValuesComeFirst() {
        let ascending: [Double] = [
            0, 1, 2, 3, 1000, 0x1p53, 1.5, 1.25, 0.5, 0.25, .leastNonzeroMagnitude, .infinity, .nan,
            -0.0, -1, -1.5, -.infinity,
        ]
        for (simpler, harder) in zip(ascending, ascending.dropFirst()) {
            #expect(
                FloatOrdering.isSimpler(simpler, than: harder),
                "\(simpler) should precede \(harder)")
            #expect(!FloatOrdering.isSimpler(harder, than: simpler))
        }
        #expect(!FloatOrdering.isSimpler(2.5, than: 2.5))
    }

    @Test func simplestValueRespectsBounds() {
        func simplest(_ min: Double, _ max: Double) -> Double {
            FloatConstraints(min: min, max: max, allowsNaN: false).simplest
        }
        #expect(simplest(-10, 10) == 0)
        #expect(simplest(-10, 10).sign == .plus)
        #expect(simplest(2.5, 10) == 3)
        #expect(simplest(2.25, 2.75) == 2.25)
        #expect(simplest(-10, -2.5) == -3)
        #expect(simplest(-10, -0.0).sign == .minus)
        #expect(simplest(.infinity, .infinity) == .infinity)
    }

    @Test func signedZerosAreDistinguished() {
        let nonNegative = FloatConstraints(min: 0.0, max: 1, allowsNaN: false)
        #expect(nonNegative.permits(0.0))
        #expect(!nonNegative.permits(-0.0))
        #expect(!nonNegative.permits(.nan))
        let nonPositive = FloatConstraints(min: -1, max: -0.0, allowsNaN: true)
        #expect(nonPositive.permits(-0.0))
        #expect(!nonPositive.permits(0.0))
        #expect(nonPositive.permits(.nan))
    }
}

@Suite struct AlphabetTests {
    @Test(arguments: [
        Alphabet.ascii, .printableASCII, .asciiLetters, .asciiDigits,
        Alphabet(charactersIn: "zebra!"), Alphabet("a"..."f", "α"..."ω", "0"..."4"),
    ])
    func shrinkOrderIsABijection(alphabet: Alphabet) {
        var seen: Set<Unicode.Scalar> = []
        for index in 0..<alphabet.count {
            let scalar = alphabet.scalar(atShrinkIndex: index)
            #expect(alphabet.shrinkIndex(of: scalar) == index)
            #expect(alphabet.contains(scalar))
            seen.insert(scalar)
        }
        #expect(seen.count == alphabet.count)
    }

    @Test func digitsAndUppercaseLettersAreSimplest() {
        #expect(Alphabet.ascii.scalar(atShrinkIndex: 0) == "0")
        #expect(Alphabet.ascii.scalar(atShrinkIndex: 9) == "9")
        #expect(Alphabet.unicode.scalar(atShrinkIndex: 0) == "0")
        #expect(Alphabet.ascii.shrinkIndex(of: "A")! < Alphabet.ascii.shrinkIndex(of: "a")!)
        #expect(Alphabet.ascii.shrinkIndex(of: "Z")! < Alphabet.ascii.shrinkIndex(of: " ")!)
        #expect(Alphabet.asciiLetters.scalar(atShrinkIndex: 0) == "A")
        #expect(Alphabet(charactersIn: "xyz").scalar(atShrinkIndex: 0) == "x")
    }

    @Test func surrogatesAreExcluded() {
        let alphabet = Alphabet(scalarValueRanges: [0xD700...0xE001])
        #expect(alphabet.count == 0x100 + 2)
        #expect(Alphabet.unicode.count == 0x110000 - 0x800)
        #expect(Alphabet.unicode.rank(of: "\u{E000}") == 0xD800)
        #expect(Alphabet.unicode.scalar(atRank: 0xD800) == "\u{E000}")
    }

    @Test func rangesMergeAndCombine() {
        let alphabet = Alphabet("a"..."c", "b"..."e", "f"..."f").union(.asciiDigits)
        #expect(alphabet.ranges == [0x30...0x39, 0x61...0x66])
        #expect(alphabet.count == 16)
        #expect(alphabet.contains("5"))
        #expect(!alphabet.contains("g"))
        #expect(alphabet.rank(of: "a") == 10)
    }
}

@Suite struct ChoiceTests {
    @Test func wideIntegersRoundTrip() {
        let values: [Int128] = [
            0, 1, -1, Int128(Int64.min), Int128(Int64.max), Int128(UInt64.max),
            Int128(UInt64.max) - 1,
        ]
        for value in values {
            #expect(WideInteger(value).value == value)
        }
        #expect(WideInteger(-1) < WideInteger(0))
        #expect(WideInteger(Int128(Int64.max)) < WideInteger(Int128(UInt64.max)))
    }

    @Test func integersOrderByDistanceFromTarget() {
        let constraints = Constraints.integer(IntegerConstraints(min: -10, max: 10))
        let ascending: [WideInteger] = [0, 1, -1, 2, -2, 10, -10]
        let keys = ascending.map { constraints.key(for: .integer($0)) }
        #expect(keys == keys.sorted())
        #expect(Set(keys.map { [$0.high, $0.low] }).count == keys.count)

        let offset = IntegerConstraints(min: 5, max: 20)
        #expect(offset.shrinkTowards == 5)
        #expect(IntegerConstraints(min: -20, max: -5).shrinkTowards == -5)
        #expect(offset.value(atDistance: 3, below: false) == 8)
        #expect(offset.value(atDistance: 3, below: true) == nil)
        #expect(offset.distance(of: 12) == (7, false))
    }

    @Test func fullWidthRangesDoNotOverflow() {
        let unsigned = IntegerConstraints(min: 0, max: Int128(UInt64.max))
        let top = WideInteger(Int128(UInt64.max))
        #expect(unsigned.distance(of: top) == (UInt64.max, false))
        #expect(unsigned.value(atDistance: .max, below: false) == top)
        #expect(Constraints.integer(unsigned).key(for: .integer(top)).high == 1)

        let signed = IntegerConstraints(min: Int128(Int64.min), max: Int128(Int64.max))
        let bottom = WideInteger(Int128(Int64.min))
        #expect(signed.distance(of: bottom) == (1 << 63, true))
        #expect(signed.value(atDistance: 1 << 63, below: true) == bottom)
        #expect(signed.value(atDistance: 1 << 63, below: false) == nil)
    }

    @Test func replayedChoicesMustFitTheirConstraints() throws {
        let testCase = TestCase(
            prefix: [.integer(7), .integer(700), .boolean(true), .string(["a", "b"])],
            extends: .none)
        let fitting = try testCase.draw(.int(in: 0...10))
        // Out of range, of the wrong kind, and outside the alphabet: all fall back to the simplest
        // choice.
        let outOfRange = try testCase.draw(.int(in: 5...10))
        let wrongKind = try testCase.draw(.int(in: -3...10))
        let outsideAlphabet = try testCase.draw(.string(of: .asciiDigits, count: 1...))
        #expect(fitting == 7)
        #expect(outOfRange == 5)
        #expect(wrongKind == 0)
        #expect(outsideAlphabet == "0")
        #expect(throws: Interrupt.overrun) {
            try testCase.draw(.bool())
        }
        #expect(testCase.nodes.count == 4)
    }
}
