/// Options that control how a property is tested.
public struct Settings: Sendable {
    /// The number of examples that must satisfy the property for it to pass.
    public var maxExamples: Int

    /// The seed of the random number generator, or `nil` to pick a different one on every run.
    ///
    /// A failing property reports its seed. Pass it here to reproduce the failure.
    public var seed: UInt64?

    /// The largest number of times a counterexample is replaced by a simpler one.
    public var maxShrinks: Int

    /// How long to spend simplifying a counterexample before reporting the best one found.
    public var shrinkTimeLimit: Duration

    /// Creates settings.
    ///
    /// - Parameters:
    ///   - maxExamples: The number of examples that must satisfy the property for it to pass.
    ///   - seed: The seed of the random number generator, or `nil` to pick a different one on every
    ///     run.
    ///   - maxShrinks: The largest number of times a counterexample is replaced by a simpler one.
    ///   - shrinkTimeLimit: How long to spend simplifying a counterexample.
    public init(
        maxExamples: Int = 100,
        seed: UInt64? = nil,
        maxShrinks: Int = 500,
        shrinkTimeLimit: Duration = .seconds(300)
    ) {
        precondition(maxExamples > 0, "maxExamples must be positive")
        self.maxExamples = maxExamples
        self.seed = seed
        self.maxShrinks = maxShrinks
        self.shrinkTimeLimit = shrinkTimeLimit
    }
}
