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
///   - first: The generator of the property's input.
///   - settings: Options such as the number of examples to test.
///   - sourceLocation: The location that failures are attributed to.
///   - property: The property to test. It must not depend on anything but its input.
public func falsify<A>(
    _ first: Generator<A>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (A) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let a = try testCase.draw(first)
        try await property(a)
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
public func falsify<A, B>(
    _ first: Generator<A>,
    _ second: Generator<B>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (A, B) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let a = try testCase.draw(first)
        let b = try testCase.draw(second)
        try await property(a, b)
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
public func falsify<A, B, C>(
    _ first: Generator<A>,
    _ second: Generator<B>,
    _ third: Generator<C>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (A, B, C) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let a = try testCase.draw(first)
        let b = try testCase.draw(second)
        let c = try testCase.draw(third)
        try await property(a, b, c)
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
public func falsify<A, B, C, D>(
    _ first: Generator<A>,
    _ second: Generator<B>,
    _ third: Generator<C>,
    _ fourth: Generator<D>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (A, B, C, D) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let a = try testCase.draw(first)
        let b = try testCase.draw(second)
        let c = try testCase.draw(third)
        let d = try testCase.draw(fourth)
        try await property(a, b, c, d)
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
public func falsify<A, B, C, D, E>(
    _ first: Generator<A>,
    _ second: Generator<B>,
    _ third: Generator<C>,
    _ fourth: Generator<D>,
    _ fifth: Generator<E>,
    settings: Settings = Settings(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: @escaping (A, B, C, D, E) async throws -> Void
) async {
    await falsify(settings: settings, sourceLocation: sourceLocation) { testCase in
        let a = try testCase.draw(first)
        let b = try testCase.draw(second)
        let c = try testCase.draw(third)
        let d = try testCase.draw(fourth)
        let e = try testCase.draw(fifth)
        try await property(a, b, c, d, e)
    }
}
