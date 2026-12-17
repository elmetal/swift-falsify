import Testing

/// Tests a property that draws its own inputs.
///
/// The property runs many times, each time with a fresh ``TestCase`` to draw random values from.
/// It fails by recording an issue, for example with `#expect`, or by throwing an error. When it
/// fails, the values it drew are simplified as far as possible and the property runs one last time
/// on the simplest failing values, so that the test report shows a minimal counterexample.
///
/// ```swift
/// @Test func sortingIsIdempotent() async {
///     await falsify { testCase in
///         let numbers = try testCase.draw(.array(of: .int()))
///         #expect(numbers.sorted().sorted() == numbers.sorted())
///     }
/// }
/// ```
///
/// - Parameters:
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but the values it draws.
public func falsify(
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (TestCase) async throws -> Void
) async {
    let engine = Engine(settings: settings, sourceLocation: sourceLocation, property: property)
    await engine.run()
}

/// Tests a property of the values of one generator.
///
/// The property runs many times with different values. It fails by recording an issue, for example
/// with `#expect`, or by throwing an error. When it fails, the value is simplified as far as
/// possible and the property runs one last time on the simplest failing value, so that the test
/// report shows a minimal counterexample.
///
/// ```swift
/// @Test func reversingTwiceIsIdentity() async {
///     await falsify(.array(of: .int())) { numbers in
///         #expect(numbers.reversed().reversed() == numbers)
///     }
/// }
/// ```
///
/// - Parameters:
///   - generator: The generator of the property's input.
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but its input.
public func falsify<Value>(
    _ generator: Generator<Value>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (Value) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let value = try testCase.draw(generator)
        try await property(value)
    }
}

/// Tests a property of the values of two generators.
///
/// Properties are tested as described for the overload that takes one generator.
///
/// - Parameters:
///   - first: The generator of the property's first input.
///   - second: The generator of the property's second input.
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but its inputs.
public func falsify<First, Second>(
    _ first: Generator<First>,
    _ second: Generator<Second>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (First, Second) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let first = try testCase.draw(first)
        let second = try testCase.draw(second)
        try await property(first, second)
    }
}

/// Tests a property of the values of three generators.
///
/// Properties are tested as described for the overload that takes one generator.
///
/// - Parameters:
///   - first: The generator of the property's first input.
///   - second: The generator of the property's second input.
///   - third: The generator of the property's third input.
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but its inputs.
public func falsify<First, Second, Third>(
    _ first: Generator<First>,
    _ second: Generator<Second>,
    _ third: Generator<Third>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (First, Second, Third) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let first = try testCase.draw(first)
        let second = try testCase.draw(second)
        let third = try testCase.draw(third)
        try await property(first, second, third)
    }
}

/// Tests a property of the values of four generators.
///
/// Properties are tested as described for the overload that takes one generator.
///
/// - Parameters:
///   - first: The generator of the property's first input.
///   - second: The generator of the property's second input.
///   - third: The generator of the property's third input.
///   - fourth: The generator of the property's fourth input.
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but its inputs.
public func falsify<First, Second, Third, Fourth>(
    _ first: Generator<First>,
    _ second: Generator<Second>,
    _ third: Generator<Third>,
    _ fourth: Generator<Fourth>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (First, Second, Third, Fourth) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let first = try testCase.draw(first)
        let second = try testCase.draw(second)
        let third = try testCase.draw(third)
        let fourth = try testCase.draw(fourth)
        try await property(first, second, third, fourth)
    }
}

/// Tests a property of the values of five generators.
///
/// Properties are tested as described for the overload that takes one generator. To test a
/// property of more than five values, draw them from a ``TestCase`` or combine generators with
/// ``Generator/zip(_:)``.
///
/// - Parameters:
///   - first: The generator of the property's first input.
///   - second: The generator of the property's second input.
///   - third: The generator of the property's third input.
///   - fourth: The generator of the property's fourth input.
///   - fifth: The generator of the property's fifth input.
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but its inputs.
public func falsify<First, Second, Third, Fourth, Fifth>(
    _ first: Generator<First>,
    _ second: Generator<Second>,
    _ third: Generator<Third>,
    _ fourth: Generator<Fourth>,
    _ fifth: Generator<Fifth>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (First, Second, Third, Fourth, Fifth) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let first = try testCase.draw(first)
        let second = try testCase.draw(second)
        let third = try testCase.draw(third)
        let fourth = try testCase.draw(fourth)
        let fifth = try testCase.draw(fifth)
        try await property(first, second, third, fourth, fifth)
    }
}
