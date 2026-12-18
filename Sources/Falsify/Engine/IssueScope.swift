import Synchronization
import Testing

/// Moves a value that is not `Sendable` into a `@Sendable` closure.
///
/// Only used where the closure is known to run while its creator is suspended waiting for it.
struct UnsafeTransfer<Value>: @unchecked Sendable {
    let value: Value
}

/// Observes, and optionally swallows, the issues recorded while a property runs.
///
/// While searching for and shrinking a counterexample the property fails many times. Those failures
/// must not reach the test report; only the final, minimal failure is reported.
struct IssueScope: Sendable {
    private let test: Test?
    private let testCase: Test.Case?

    /// Captures the Swift Testing test that is running.
    init() {
        test = Test.current
        testCase = Test.Case.current
    }

    /// Runs `body` and returns the number of failures it recorded.
    ///
    /// - Parameters:
    ///   - suppressingIssues: Whether to keep the recorded issues out of the test report.
    ///   - isolation: The actor to run `body` on.
    ///   - body: The work to observe.
    /// - Returns: The number of failures recorded while `body` ran.
    func run(
        suppressingIssues: Bool,
        isolation: isolated (any Actor)? = #isolation,
        _ body: @escaping () async -> Void
    ) async -> Int {
        let failureCount = Mutex(0)

        guard let test else {
            // Outside of a test there is no report to protect, but failures still need counting.
            await withKnownIssue(isIntermittent: true) {
                await body()
            } matching: { issue in
                if issue.isFailure {
                    failureCount.withLock { $0 += 1 }
                }
                return suppressingIssues
            }
            return failureCount.withLock { $0 }
        }

        let trait = IssueHandlingTrait.compactMapIssues { issue in
            if issue.isFailure {
                failureCount.withLock { $0 += 1 }
            }
            return suppressingIssues ? nil : issue
        }
        // The scope runs its closure off the caller's actor. Hop back before calling `body`, which
        // expects to stay on it.
        let transfer = UnsafeTransfer(value: body)
        let actor: (any Actor)? = isolation
        try? await trait.provideScope(for: test, testCase: testCase) {
            await Self.call(transfer, isolation: actor)
        }
        return failureCount.withLock { $0 }
    }

    private static func call(
        _ body: UnsafeTransfer<() async -> Void>,
        isolation: isolated (any Actor)?
    ) async {
        await body.value()
    }
}
