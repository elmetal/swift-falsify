import Testing

@testable import Falsify

@Suite struct MinimizerTests {
    @Test(arguments: [0, 1, 2, 3, 4, 5, 37, 255, 256, 1 << 40, .max] as [UInt64])
    func findsLargestAcceptableInteger(limit: UInt64) async {
        #expect(await findInteger { $0 <= limit } == limit)
    }

    @Test(arguments: [0, 1, 2, 3, 37, 255, 256, 1000, 1 << 40, (1 << 63) + 12345] as [UInt64])
    func minimizesIntegersToThreshold(threshold: UInt64) async {
        #expect(await IntegerMinimizer.minimize(.max) { $0 >= threshold } == threshold)
    }

    @Test func minimizesIntegersWithIrregularTests() async {
        #expect(await IntegerMinimizer.minimize(1_000_001) { $0 % 2 == 1 && $0 > 10 } == 11)
    }

    @Test func minimizesSequences() async {
        let minimizer = SequenceMinimizer([9, 3, 7, 200, 5, 1, 8], minCount: 0) { candidate in
            candidate.contains { $0 >= 100 } && candidate.count >= 2
        }
        await minimizer.run()
        #expect(minimizer.current == [0, 100])
    }

    @Test(arguments: [
        (1234.5678, 1000.0, 1000.0), (1e300, 3.5, 4.0), (-17.25, 3.5, 4.0), (0.7, 0.1, 1.0),
        (Double.infinity, 1e100, 1e100), (Double.nan, 2.0, 2.0),
    ])
    func minimizesFloats(initial: Double, threshold: Double, expected: Double) async {
        let minimizer = FloatMinimizer(initial) { $0.isNaN || abs($0) >= threshold }
        await minimizer.run()
        #expect(minimizer.current == expected)
    }
}
