import Testing

/// The outcome of running a property on one test case, ordered from least to most useful.
enum Status: Int, Comparable {
    /// The test case needed more choices than were available.
    case overrun
    /// The test case did not satisfy an assumption or a filter.
    case invalid
    /// The property held.
    case valid
    /// The property failed.
    case interesting

    static func < (lhs: Status, rhs: Status) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Everything the engine remembers about one run of a property.
struct Execution {
    var status: Status
    var nodes: [ChoiceNode]
    var spans: [Span]
    var draws: [String]

    var choices: [Choice] {
        nodes.map(\.value)
    }
}

/// Searches for a counterexample to a property, simplifies it and reports it.
struct Engine {
    let settings: Settings
    let sourceLocation: SourceLocation
    let property: (TestCase) async throws -> Void
    private let issues = IssueScope()

    init(
        settings: Settings,
        sourceLocation: SourceLocation,
        property: @escaping (TestCase) async throws -> Void
    ) {
        self.settings = settings
        self.sourceLocation = sourceLocation
        self.property = property
    }

    /// Runs the property on a test case.
    ///
    /// - Parameters:
    ///   - testCase: The source of the property's inputs.
    ///   - reportingIssues: Whether failures of the property show up in the test report.
    /// - Returns: What the property did with the test case.
    func execute(_ testCase: TestCase, reportingIssues: Bool = false) async -> Execution {
        let property = self.property
        let sourceLocation = self.sourceLocation
        let outcome = Outcome()
        let failureCount = await issues.run(suppressingIssues: !reportingIssues) {
            do {
                try await property(testCase)
            } catch let interrupt as Interrupt {
                testCase.stop(interrupt)
            } catch is CancellationError where Task.isCancelled {
                // The task running the property was cancelled, which says nothing about the
                // property itself.
                testCase.stop(.invalid)
            } catch {
                outcome.didThrow = true
                // A failed `#require` has already recorded its issue.
                if reportingIssues, !(error is ExpectationFailedError) {
                    Issue.record(error, sourceLocation: sourceLocation)
                }
            }
        }
        testCase.freeze()

        let status: Status
        if failureCount > 0 || outcome.didThrow {
            // A failure stands even when the test case was discarded or ran out of choices
            // afterwards: the property had already failed on the values drawn up to that point.
            status = .interesting
        } else {
            switch testCase.interrupt {
            case .overrun: status = .overrun
            case .invalid: status = .invalid
            case nil: status = .valid
            }
        }
        return Execution(
            status: status, nodes: testCase.nodes, spans: testCase.spans,
            draws: testCase.draws ?? [])
    }

    /// Looks for a counterexample and simplifies it.
    func search() async -> SearchResult {
        var systemGenerator = SystemRandomNumberGenerator()
        let seed = settings.seed ?? systemGenerator.next()
        var generator = Xoshiro256(seed: seed)

        let (attemptLimit, overflow) = settings.maxExamples.multipliedReportingOverflow(by: 10)
        let maxAttempts = overflow ? Int.max : attemptLimit
        var result = SearchResult(seed: seed)
        var failure: Execution?
        while result.validCount < settings.maxExamples, result.attempts < maxAttempts,
            !Task.isCancelled
        {
            // The simplest test case comes first: if it fails there is nothing left to shrink.
            let testCase = TestCase(
                extends: result.attempts == 0 ? .simplest : .random(seed: generator.next()))
            result.attempts += 1
            let execution = await execute(testCase)
            if execution.status == .interesting {
                failure = execution
                break
            }
            if execution.status == .valid {
                result.validCount += 1
            } else if execution.status == .overrun {
                result.overrunCount += 1
            }
        }
        guard let failure else {
            return result
        }

        let shrinker = Shrinker(
            initial: failure, maxShrinks: settings.maxShrinks,
            timeLimit: settings.shrinkTimeLimit
        ) { choices in
            await execute(TestCase(prefix: choices, extends: .none))
        }
        await shrinker.shrink()
        result.counterexample = shrinker.best
        result.shrinks = shrinker.shrinks
        return result
    }

    /// Tests the property and records an issue if it does not hold.
    func run() async {
        let result = await search()
        guard let counterexample = result.counterexample else {
            // A cancelled search stopped early on purpose, so falling short is not worth reporting.
            if !Task.isCancelled {
                reportShortfall(result)
            }
            return
        }

        // Run the minimal counterexample once more, this time letting its failures through.
        let replay = TestCase(prefix: counterexample.choices, extends: .none, recordsDraws: true)
        let final = await execute(replay, reportingIssues: true)

        var message: String
        if final.status == .interesting {
            message = "Property falsified after \(counted(result.validCount + 1, "test"))"
            message += " and \(counted(result.shrinks, "shrink"))."
        } else if Task.isCancelled {
            message = "Property failed while searching for a counterexample, but the task was"
            message += " cancelled before the counterexample could be replayed."
        } else {
            message = "Property failed while searching for a counterexample, but passed when the"
            message += " counterexample was replayed. The property is probably not deterministic."
        }
        if !final.draws.isEmpty {
            message += "\nCounterexample:"
            for (index, draw) in final.draws.enumerated() {
                message += "\n  #\(index + 1): \(draw)"
            }
        }
        message += "\nReproduce with: Settings(seed: \(Self.format(seed: result.seed)))"
        Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation)
    }

    private func reportShortfall(_ result: SearchResult) {
        let validCount = result.validCount
        guard validCount < settings.maxExamples else { return }
        // Test cases are lost for two unrelated reasons, which call for different remedies.
        let overrunCount = result.overrunCount
        let discardedCount = result.attempts - validCount - overrunCount
        let sizeLimit = "the size limit of \(TestCase.maxCost) choices per test case"

        var message = "Only \(validCount) of \(counted(result.attempts, "generated test case"))"
        if overrunCount == 0 {
            message += " satisfied the property's assumptions and filters"
        } else if discardedCount == 0 {
            message += " stayed within \(sizeLimit)"
        } else {
            message += " could be used: \(discardedCount) did not satisfy the property's"
            message += " assumptions and filters and \(overrunCount) exceeded \(sizeLimit)"
        }
        if validCount == 0 {
            message += ", so the property was never tested."
        } else {
            message += ", fewer than the \(settings.maxExamples) requested."
        }
        if discardedCount > 0 || overrunCount == 0 {
            message +=
                " Generate acceptable values directly instead of discarding unacceptable ones."
        }
        if overrunCount > 0 {
            message += " Generate smaller values, for example shorter collections, strings or byte"
            message += " sequences: every number, Boolean, string scalar and byte is one choice."
        }
        message += "\nReproduce with: Settings(seed: \(Self.format(seed: result.seed)))"
        Issue.record(
            Comment(rawValue: message), severity: validCount == 0 ? .error : .warning,
            sourceLocation: sourceLocation)
    }

    private func counted(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    static func format(seed: UInt64) -> String {
        "0x" + String(seed, radix: 16, uppercase: true)
    }
}

/// What a search for a counterexample found.
struct SearchResult {
    var seed: UInt64
    /// The number of test cases the property held for.
    var validCount = 0
    /// The number of test cases generated, including discarded ones.
    var attempts = 0
    /// The number of test cases that needed more choices than a test case may make.
    var overrunCount = 0
    /// The simplest failing test case, if the property failed.
    var counterexample: Execution?
    /// The number of times the counterexample was replaced by a simpler one.
    var shrinks = 0
}

/// What happened inside the property, shared with the closure that runs it.
private final class Outcome {
    var didThrow = false
}
