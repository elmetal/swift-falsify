# swift-falsify

Property-based testing for [Swift Testing](https://developer.apple.com/documentation/testing), with
Hypothesis-style shrinking and no dependencies.

```swift
import Falsify
import Testing

@Test func arraysHaveNoDuplicates() async {
    await falsify(.array(of: .int(in: 0...100))) { numbers in
        #expect(Set(numbers).count == numbers.count)
    }
}
```

`falsify` runs the property on many generated inputs. When an expectation fails or an error is
thrown, it searches for the simplest input that still fails, replays the property on it so that the
failed expectation is reported with simple values, and adds a summary:

```text
Expectation failed: Set(numbers).count == numbers.count
  Set(numbers).count → 1
  numbers.count → 2
Property falsified after 3 tests and 6 shrinks.
Counterexample:
  #1: [0, 0]
Reproduce with: Settings(seed: 0x9650A9DEBB50CF33)
```

## Generators

Generators are values of type `Generator<Value>`:

```swift
Generator.int(in: 0...100)
Generator.double()
Generator.string(of: .asciiLetters, count: 1...12)
Generator.array(of: .bool(), count: ..<10)
Generator.dictionary(keys: .int(), values: .string())
Generator.one(of: .constant(0), .int(in: 100...200))
Generator.int().map { $0 * 2 }.filter { $0 != 4 }
```

A chain that starts with a dot, such as `.int().map { … }`, only compiles when `map` keeps the type
of the values. To produce another type where the context expects a generator, write the base type
out or use the static `map(_:_:)`:

```swift
enum Command { case push(Int), pop }

let commands: Generator<Command> = .one(
    of: .map(.int(in: 0...9)) { .push($0) },
    .constant(.pop)
)
```

A property can also draw values while it runs, including values that depend on earlier draws:

```swift
await falsify { testCase in
    let count = try testCase.draw(.int(in: 0...10))
    let items = try testCase.draw(.array(of: .int(), count: count))
    #expect(items.count == count)
}
```

## Shrinking

Counterexamples are simplified by shrinking the sequence of random choices that produced them, not
the generated values. Every generator shrinks automatically, including generators built with `map`,
`flatMap` and `filter`, and a shrunk value is always one the generator could have produced.

## Requirements

Swift 6.4 or later. XCTest is not supported.
