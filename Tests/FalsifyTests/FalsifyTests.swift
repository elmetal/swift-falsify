import Synchronization
import Testing

@testable import Falsify

/// Runs `body` and returns the issues it recorded instead of letting them fail the current test.
private func issues(recordedBy body: @Sendable () async -> Void) async -> [Issue] {
    let recorded = Mutex<[Issue]>([])
    let trait = IssueHandlingTrait.compactMapIssues { issue in
        recorded.withLock { $0.append(issue) }
        return nil
    }
    guard let test = Test.current else {
        return []
    }
    try? await trait.provideScope(for: test, testCase: Test.Case.current, performing: body)
    return recorded.withLock { $0 }
}

private func message(of issue: Issue?) -> String {
    issue?.comments.map(\.rawValue).joined(separator: "\n") ?? ""
}

@Suite struct FalsifyTests {
    @Test func passingPropertyRecordsNothing() async {
        let runs = Mutex(0)
        let recorded = await issues {
            await falsify(.int(), .string(), settings: Settings(maxExamples: 250)) { _, _ in
                runs.withLock { $0 += 1 }
            }
        }
        #expect(recorded.isEmpty)
        #expect(runs.withLock { $0 } == 250)
    }

    @Test func failedExpectationIsReportedOnceWithMinimalCounterexample() async {
        let recorded = await issues {
            await falsify(.int(in: 0...10_000), .bool(), settings: Settings(seed: 1)) { number, _ in
                #expect(number < 100)
            }
        }
        // The expectation of the final replay, followed by the summary.
        #expect(recorded.count == 2)
        if case .expectationFailed = recorded.first?.kind {
        } else {
            Issue.record("Expected the replayed expectation failure, got \(recorded)")
        }
        let summary = message(of: recorded.last)
        #expect(summary.contains("Property falsified after"))
        #expect(summary.contains("#1: 100"))
        #expect(summary.contains("#2: false"))
        #expect(summary.contains("Reproduce with: Settings(seed: 0x1)"))
    }

    @Test func thrownErrorIsReported() async {
        struct Failure: Error {}
        let recorded = await issues {
            await falsify(.array(of: .int(in: 0...9))) { numbers in
                if numbers.count >= 2 {
                    throw Failure()
                }
            }
        }
        #expect(recorded.count == 2)
        #expect(recorded.first?.error is Failure)
        #expect(message(of: recorded.last).contains("#1: [0, 0]"))
    }

    @Test func failedRequirementIsNotReportedTwice() async {
        let recorded = await issues {
            await falsify(.int(in: 0...100)) { number in
                _ = try #require(number < 10 ? number : nil)
            }
        }
        #expect(recorded.count == 2)
        #expect(message(of: recorded.last).contains("#1: 10"))
    }

    @Test func drawnValuesAreReported() async {
        let recorded = await issues {
            await falsify { testCase in
                let count = try testCase.draw(.int(in: 1...5))
                let text = try testCase.draw(.string(of: .asciiLetters, count: count))
                #expect(text.count < 3)
            }
        }
        let summary = message(of: recorded.last)
        #expect(summary.contains("#1: 3"))
        #expect(summary.contains("#2: \"AAA\""))
    }

    @Test func knownIssuesInsidePropertyAreNotFailures() async {
        let recorded = await issues {
            await falsify(.int()) { _ in
                withKnownIssue {
                    Issue.record("Known")
                }
            }
        }
        #expect(recorded.allSatisfy { !$0.isFailure })
    }

    @Test func assumptionsDiscardTestCases() async {
        let recorded = await issues {
            await falsify(.int(in: -5...5), .int(in: -5...5)) { dividend, divisor in
                try assume(divisor != 0)
                #expect((dividend / divisor) * divisor + dividend % divisor == dividend)
            }
            await falsify { testCase in
                let number = try testCase.draw(.int(in: 0...9))
                try testCase.assume(number != 3)
                #expect(number != 3)
            }
        }
        #expect(recorded.isEmpty)
    }

    @Test func unsatisfiableAssumptionIsAnError() async {
        let recorded = await issues {
            await falsify(.int(), settings: Settings(maxExamples: 20)) { _ in
                try assume(false)
            }
        }
        #expect(recorded.count == 1)
        #expect(recorded.first?.isFailure == true)
        #expect(message(of: recorded.first).contains("never tested"))
    }

    @Test func failureBeforeAssumptionIsReported() async {
        let recorded = await issues {
            await falsify(.int(in: 0...100)) { number in
                #expect(number.isMultiple(of: 2))
                try assume(number.isMultiple(of: 2))
            }
        }
        // The expectation of the final replay, followed by the summary.
        #expect(recorded.count == 2)
        #expect(message(of: recorded.last).contains("#1: 1\n"))
    }

    @Test func oversizedTestCasesAreReportedAsTooLarge() async {
        let recorded = await issues {
            await falsify(.bytes(count: TestCase.maxCost), settings: Settings(maxExamples: 5)) {
                _ in
            }
        }
        #expect(recorded.count == 1)
        #expect(recorded.first?.isFailure == true)
        let summary = message(of: recorded.first)
        #expect(summary.contains("never tested"))
        #expect(summary.contains("size limit of \(TestCase.maxCost) choices"))
        #expect(!summary.contains("assumptions"))
    }

    @Test(arguments: [true, false])
    func cancellationEndsTheSearchQuietly(observesCancellation: Bool) async {
        let runs = Mutex(0)
        let recorded = await Task {
            await issues {
                await falsify(.int(), settings: Settings(maxExamples: 1000)) { _ in
                    let count = runs.withLock { count in
                        count += 1
                        return count
                    }
                    if count == 10 {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                    if observesCancellation {
                        try Task.checkCancellation()
                    }
                }
            }
        }.value
        #expect(recorded.isEmpty)
        #expect(runs.withLock { $0 } == 10)
    }

    @Test func cancellationEndsShrinking() async {
        struct Failure: Error {}
        let runsAfterCancellation = Mutex(0)
        let (foundCounterexample, shrinks) = await Task {
            let engine = Engine(settings: Settings(seed: 1), sourceLocation: #_sourceLocation) {
                testCase in
                if Task.isCancelled {
                    runsAfterCancellation.withLock { $0 += 1 }
                }
                if try testCase.draw(.int(in: 0...10_000)) >= 500 {
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw Failure()
                }
            }
            let result = await engine.search()
            return (result.counterexample != nil, result.shrinks)
        }.value
        #expect(foundCounterexample)
        #expect(shrinks == 0)
        #expect(runsAfterCancellation.withLock { $0 } == 0)
    }

    @Test func rarelySatisfiedAssumptionIsAWarning() async {
        let recorded = await issues {
            await falsify(.int(in: 0...99), settings: Settings(maxExamples: 100, seed: 3)) {
                number in
                try assume(number < 5)
            }
        }
        #expect(recorded.count == 1)
        #expect(recorded.first?.severity == .warning)
    }

    @Test func seedDeterminesGeneratedValues() async {
        func values(seed: UInt64) async -> [[Int]] {
            let seen = Mutex<[[Int]]>([])
            await falsify(.array(of: .int()), settings: Settings(maxExamples: 50, seed: seed)) {
                numbers in
                seen.withLock { $0.append(numbers) }
            }
            return seen.withLock { $0 }
        }
        let first = await values(seed: 99)
        #expect(first.count == 50)
        #expect(await values(seed: 99) == first)
        #expect(await values(seed: 100) != first)
    }

    @Test func firstTestCaseIsTheSimplest() async {
        var first: (Int, [String], Double)?
        await falsify(.int(in: 3...9), .array(of: .string()), .double()) {
            number, strings, double in
            if first == nil {
                first = (number, strings, double)
            }
        }
        #expect(first?.0 == 3)
        #expect(first?.1 == [])
        #expect(first?.2 == 0)
    }

    @Test func flakyPropertyIsReported() async {
        let recorded = await issues {
            let failures = Mutex(0)
            await falsify(.int(in: 0...0)) { _ in
                // Fails during the search, then passes when the counterexample is replayed.
                let count = failures.withLock { count in
                    count += 1
                    return count
                }
                #expect(count > 1)
            }
        }
        #expect(recorded.count == 1)
        #expect(message(of: recorded.first).contains("not deterministic"))
    }
}

@MainActor final class Counter {
    var value = 0
}

@Suite struct IsolationTests {
    @MainActor @Test func propertyRunsOnTheCallersActor() async {
        let counter = Counter()
        var runs = 0
        await falsify(.int(in: 1...3), settings: Settings(maxExamples: 30)) { number in
            MainActor.assertIsolated()
            counter.value += number
            runs += 1
        }
        #expect(runs == 30)
        #expect(counter.value >= 30)
    }

    @MainActor @Test func propertyKeepsItsActorWhileShrinking() async {
        struct Failure: Error {}
        var smallest = Int.max
        await withKnownIssue {
            await falsify(.int(in: 0...1000)) { number in
                MainActor.assertIsolated()
                if number >= 500 {
                    smallest = min(smallest, number)
                    throw Failure()
                }
            }
        }
        #expect(smallest == 500)
    }
}
