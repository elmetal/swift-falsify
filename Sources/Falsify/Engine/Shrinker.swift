/// Simplifies a failing test case by simplifying the choices that produced it.
///
/// The shrinker never looks at generated values. It edits the choice sequence (deleting, reordering
/// and lowering choices), replays the property on the result, and keeps every edit that still fails
/// and is simpler than the best test case so far. Because generators interpret whatever sequence
/// they are given, every candidate is a value the generators could have produced.
final class Shrinker {
    private(set) var best: Execution
    private(set) var shrinks = 0

    private var choices: [Choice]
    /// The hash values of the candidates tried so far.
    ///
    /// Keeping the candidates themselves would cost memory proportional to their length for every
    /// attempt, which adds up to gigabytes for long choice sequences. A hash collision only makes
    /// the shrinker skip a candidate it has not actually tried.
    private var attempted: Set<Int> = []
    /// The result of the most recent candidate that was actually run.
    private var lastExecution: Execution?
    private let maxShrinks: Int
    private let deadline: ContinuousClock.Instant
    private let run: ([Choice]) async -> Execution

    init(
        initial: Execution,
        maxShrinks: Int,
        timeLimit: Duration,
        run: @escaping ([Choice]) async -> Execution
    ) {
        self.best = initial
        self.choices = initial.choices
        self.maxShrinks = maxShrinks
        self.deadline = ContinuousClock.now + timeLimit
        self.run = run
    }

    private var nodes: [ChoiceNode] { best.nodes }
    private var spans: [Span] { best.spans }

    private var isExhausted: Bool {
        shrinks >= maxShrinks || ContinuousClock.now >= deadline || Task.isCancelled
    }

    /// Runs shrink passes until none of them makes progress.
    func shrink() async {
        var shrinksBefore: Int
        repeat {
            shrinksBefore = shrinks
            await removeDiscardedSpans()
            await deleteSpans()
            await deleteChunks()
            await simplifySpans()
            await replaceSpansWithDescendants()
            await reorderSiblingSpans()
            await minimizeNodes()
            await minimizeDuplicates()
            await redistributeIntegers()
        } while shrinks != shrinksBefore && !isExhausted
    }

    // MARK: - Candidates

    /// Replays a candidate and adopts it if it fails and is simpler than the best test case.
    ///
    /// - Returns: `true` if the candidate was adopted or is the best test case already.
    private func consider(_ candidate: [Choice]) async -> Bool {
        if candidate == choices {
            return true
        }
        guard !isExhausted, attempted.insert(candidate.hashValue).inserted else {
            return false
        }
        let execution = await run(candidate)
        lastExecution = execution
        guard execution.status == .interesting, isSimpler(execution.nodes, than: best.nodes) else {
            return false
        }
        best = execution
        choices = execution.choices
        shrinks += 1
        return true
    }

    /// Like `consider(_:)`, but only reports candidates that changed the best test case.
    private func improves(_ candidate: [Choice]) async -> Bool {
        let shrinksBefore = shrinks
        return await consider(candidate) && shrinks != shrinksBefore
    }

    /// Replaces the choices at the given positions with one value.
    private func replace(_ indices: [Int], with value: Choice) async -> Bool {
        var candidate = choices
        for index in indices {
            guard index < nodes.count, !nodes[index].wasForced,
                nodes[index].constraints.permits(value)
            else {
                return false
            }
            candidate[index] = value
        }
        lastExecution = nil
        if await consider(candidate) {
            return true
        }

        // Lowering a choice that controls how much is generated after it, such as a length, leaves
        // choices behind that nothing reads anymore. Deleting them may realign the rest.
        guard let execution = lastExecution, execution.status == .valid, let last = indices.last
        else {
            return false
        }
        let lost = candidate.count - execution.nodes.count
        let start = last + 1
        guard lost > 0, start + lost <= candidate.count else {
            return false
        }
        candidate.removeSubrange(start..<(start + lost))
        return await consider(candidate)
    }

    // MARK: - Structural passes

    /// Deletes everything that was generated and then thrown away, for example by a filter.
    private func removeDiscardedSpans() async {
        while true {
            var candidate: [Choice] = []
            var cursor = 0
            for span in spans
            where span.isDiscarded && span.start >= cursor && span.end > span.start {
                candidate += choices[cursor..<span.start]
                cursor = span.end
            }
            guard cursor > 0 else { return }
            candidate += choices[cursor...]
            guard await improves(candidate) else { return }
        }
    }

    /// Deletes the choices of one generator at a time, which removes collection elements.
    private func deleteSpans() async {
        var index = 0
        var previous: Range<Int>?
        while index < spans.count {
            let range = spans[index].start..<spans[index].end
            guard !range.isEmpty, range != previous else {
                index += 1
                continue
            }
            var candidate = choices
            candidate.removeSubrange(range)
            if await improves(candidate) {
                // The spans changed. Look at the same position again.
                previous = nil
            } else {
                previous = range
                index += 1
            }
        }
    }

    /// Deletes runs of adjacent choices regardless of which generators made them.
    private func deleteChunks() async {
        for size in [8, 4, 2, 1] {
            var start = choices.count - size
            while start >= 0 {
                if start + size <= choices.count {
                    var candidate = choices
                    candidate.removeSubrange(start..<(start + size))
                    _ = await consider(candidate)
                }
                start -= 1
            }
        }
    }

    /// Replaces all choices of one generator with the simplest ones.
    private func simplifySpans() async {
        var index = 0
        while index < spans.count {
            let span = spans[index]
            index += 1
            guard span.end - span.start >= 2 else { continue }
            var candidate = choices
            for position in span.start..<span.end where !nodes[position].wasForced {
                candidate[position] = nodes[position].constraints.simplest
            }
            _ = await consider(candidate)
        }
    }

    /// Replaces the output of a generator with the output of the same kind of generator nested
    /// inside it, which collapses recursive structures.
    private func replaceSpansWithDescendants() async {
        var index = 0
        outer: while index < spans.count {
            let span = spans[index]
            var inner = index + 1
            while inner < spans.count, spans[inner].start < span.end {
                let descendant = spans[inner]
                inner += 1
                guard descendant.label == span.label, descendant.end <= span.end,
                    descendant.end - descendant.start < span.end - span.start
                else {
                    continue
                }
                var candidate = Array(choices[..<span.start])
                candidate += choices[descendant.start..<descendant.end]
                candidate += choices[span.end...]
                if await improves(candidate) {
                    continue outer
                }
            }
            index += 1
        }
    }

    /// Sorts interchangeable sibling regions, such as the elements of an array, so that
    /// counterexamples do not depend on the order in which they happened to be generated.
    private func reorderSiblingSpans() async {
        var madeProgress = true
        while madeProgress {
            madeProgress = false
            groups: for group in siblingGroups() {
                let contents = group.map { Array(nodes[spans[$0].start..<spans[$0].end]) }

                let sorted = contents.enumerated().sorted { left, right in
                    if isSimpler(left.element, than: right.element) { return true }
                    if isSimpler(right.element, than: left.element) { return false }
                    return left.offset < right.offset
                }
                if await improves(rebuild(group, with: sorted.map(\.element))) {
                    madeProgress = true
                    break groups
                }

                for position in 0..<(group.count - 1)
                where isSimpler(contents[position + 1], than: contents[position]) {
                    var swapped = contents
                    swapped.swapAt(position, position + 1)
                    if await improves(rebuild(group, with: swapped)) {
                        madeProgress = true
                        break groups
                    }
                }
            }
        }
    }

    /// Groups of non-empty spans that share a parent and a label, in order of appearance.
    private func siblingGroups() -> [[Int]] {
        struct GroupKey: Hashable {
            var parent: Int
            var label: UInt64
        }
        var order: [GroupKey] = []
        var members: [GroupKey: [Int]] = [:]
        var ancestors: [Int] = []
        for (index, span) in spans.enumerated() {
            while let last = ancestors.last, spans[last].depth >= span.depth {
                ancestors.removeLast()
            }
            let key = GroupKey(parent: ancestors.last ?? -1, label: span.label)
            ancestors.append(index)
            guard span.end > span.start else { continue }
            if members[key] == nil {
                order.append(key)
            }
            members[key, default: []].append(index)
        }
        return order.compactMap { key in
            members[key].flatMap { $0.count >= 2 ? $0 : nil }
        }
    }

    /// The choice sequence with the regions of the given sibling spans replaced, in order.
    private func rebuild(_ group: [Int], with contents: [[ChoiceNode]]) -> [Choice] {
        var candidate: [Choice] = []
        var cursor = 0
        for (spanIndex, content) in zip(group, contents) {
            let span = spans[spanIndex]
            candidate += choices[cursor..<span.start]
            candidate += content.map(\.value)
            cursor = span.end
        }
        candidate += choices[cursor...]
        return candidate
    }

    // MARK: - Value passes

    /// Simplifies every choice on its own.
    private func minimizeNodes() async {
        var index = nodes.count - 1
        while index >= 0 {
            if index < nodes.count {
                await minimizeValue(at: [index])
            }
            index -= 1
        }
    }

    /// Simplifies equal choices together, for properties that only fail when values coincide.
    private func minimizeDuplicates() async {
        var counts: [Choice: Int] = [:]
        var order: [Choice] = []
        for node in nodes where !node.wasForced && !node.isSimplest {
            if case .boolean = node.value { continue }
            counts[node.value, default: 0] += 1
            if counts[node.value] == 2 {
                order.append(node.value)
            }
        }
        for value in order {
            let indices = nodes.indices.filter { nodes[$0].value == value && !nodes[$0].wasForced }
            if indices.count >= 2 {
                await minimizeValue(at: indices)
            }
        }
    }

    /// Lowers one integer while raising a later one by the same amount, for properties that depend
    /// on a sum.
    private func redistributeIntegers() async {
        var index = 0
        while index < nodes.count {
            let first = index
            index += 1
            var partners = 0
            for second in (first + 1)..<min(first + 9, nodes.count) where partners < 2 {
                guard second < nodes.count, !nodes[first].wasForced, !nodes[second].wasForced,
                    case .integer(let firstConstraints) = nodes[first].constraints,
                    case .integer(let firstValue) = nodes[first].value,
                    case .integer(let secondConstraints) = nodes[second].constraints,
                    case .integer(let secondValue) = nodes[second].value
                else {
                    continue
                }
                partners += 1
                let (distance, isBelow) = firstConstraints.distance(of: firstValue)
                guard distance != 0 else { break }
                let count = nodes.count
                await findInteger { amount in
                    guard amount <= distance, self.nodes.count == count,
                        let lowered = firstConstraints.value(
                            firstValue, movedBy: amount, up: isBelow),
                        let raised = secondConstraints.value(
                            secondValue, movedBy: amount, up: !isBelow)
                    else {
                        return false
                    }
                    var candidate = self.choices
                    candidate[first] = .integer(lowered)
                    candidate[second] = .integer(raised)
                    return await self.consider(candidate)
                }
            }
        }
    }

    /// Simplifies the value shared by the choices at the given positions.
    private func minimizeValue(at indices: [Int]) async {
        guard let first = indices.first, first < nodes.count else { return }
        let node = nodes[first]
        guard !node.wasForced, !node.isSimplest else { return }
        let simplest = node.constraints.simplest
        if node.value != simplest, await replace(indices, with: simplest) {
            return
        }

        switch (node.value, node.constraints) {
        case (.integer(let value), .integer(let constraints)):
            await minimizeInteger(value, constraints, at: indices)
        case (.float(let bits), .float):
            let minimizer = FloatMinimizer(Double(bitPattern: bits)) { candidate in
                await self.replace(indices, with: .float(candidate.bitPattern))
            }
            await minimizer.run()
        case (.string(let scalars), .string(let constraints)):
            let alphabet = constraints.alphabet
            let initial = scalars.compactMap { alphabet.shrinkIndex(of: $0).map(UInt32.init) }
            guard initial.count == scalars.count else { return }
            let minimizer = SequenceMinimizer(initial, minCount: constraints.minSize) {
                candidate in
                let scalars = candidate.map { alphabet.scalar(atShrinkIndex: Int($0)) }
                return await self.replace(indices, with: .string(scalars))
            }
            await minimizer.run()
        case (.bytes(let bytes), .bytes(let constraints)):
            let minimizer = SequenceMinimizer(
                bytes.map(UInt32.init), minCount: constraints.minSize
            ) { candidate in
                await self.replace(indices, with: .bytes(candidate.map(UInt8.init)))
            }
            await minimizer.run()
        default:
            // Booleans only have the simplest value left to try.
            return
        }
    }

    private func minimizeInteger(
        _ value: WideInteger,
        _ constraints: IntegerConstraints,
        at indices: [Int]
    ) async {
        var (distance, isBelow) = constraints.distance(of: value)

        // Values above the target are simpler than values the same distance below it.
        if isBelow, let mirrored = constraints.value(atDistance: distance, below: false),
            await replace(indices, with: .integer(mirrored))
        {
            isBelow = false
        }

        distance = await minimizeDistance(distance, below: isBelow, constraints, at: indices)

        // The value just short of the mirror image is simpler still: with a target of zero, -1
        // comes before 2.
        if !isBelow, distance >= 2,
            let mirrored = constraints.value(atDistance: distance - 1, below: true),
            await replace(indices, with: .integer(mirrored))
        {
            _ = await minimizeDistance(distance - 1, below: true, constraints, at: indices)
        }
    }

    private func minimizeDistance(
        _ distance: UInt64,
        below isBelow: Bool,
        _ constraints: IntegerConstraints,
        at indices: [Int]
    ) async -> UInt64 {
        await IntegerMinimizer.minimize(distance) { candidate in
            guard let value = constraints.value(atDistance: candidate, below: isBelow) else {
                return false
            }
            return await self.replace(indices, with: .integer(value))
        }
    }
}
