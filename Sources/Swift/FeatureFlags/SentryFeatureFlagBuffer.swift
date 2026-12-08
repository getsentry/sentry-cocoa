import Foundation

// swiftlint:disable missing_docs

// Keep in sync with the default of Options.maxFeatureFlags.
let defaultMaxScopeFeatureFlags = 100
private let maxSpanFeatureFlags = 10

final class SentryFeatureFlagBuffer {
    private struct State {
        var evaluations: [SentryFeatureFlagEvaluation] {
            didSet { contextSnapshot = nil }
        }
        var indexesByFlag: [String: Int]
        var contextSnapshot: NSDictionary?
    }

    private let maxSize: Int
    private let overflowBehavior: SentryFeatureFlagBufferOverflowBehavior
    private let state: SentryMutex<State>

    init(maxSize: Int,
         overflowBehavior: SentryFeatureFlagBufferOverflowBehavior,
         evaluations: [SentryFeatureFlagEvaluation] = []) {
        self.maxSize = maxSize
        self.overflowBehavior = overflowBehavior
        let capacity = max(maxSize, 0)
        var evals = evaluations
        evals.reserveCapacity(capacity)
        var indexes = [String: Int]()
        indexes.reserveCapacity(capacity)
        self.state = SentryMutex(State(evaluations: evals, indexesByFlag: indexes))
        state.withLock { Self.rebuildIndexes(&$0) }
    }

    /// Creates the buffer backing a scope.
    ///
    /// - Parameter maxSize: How many unique evaluations to retain. Defaults to the 100 the spec
    ///   prescribes; configurable through `Options.maxFeatureFlags`.
    static func scopeBuffer(maxSize: Int = defaultMaxScopeFeatureFlags) -> SentryFeatureFlagBuffer {
        SentryFeatureFlagBuffer(
            // Error events record the most recent, unique feature flag evaluations.
            // https://develop.sentry.dev/sdk/foundations/client/integrations/feature-flags/#tracking-feature-flag-evaluations
            maxSize: maxSize,
            overflowBehavior: .dropOldest
        )
    }

    static func spanBuffer() -> SentryFeatureFlagBuffer {
        SentryFeatureFlagBuffer(
            // Spans track the first 10 feature flags evaluated within the span's scope.
            // https://develop.sentry.dev/sdk/foundations/client/integrations/feature-flags/#tracking-feature-flag-evaluations
            maxSize: maxSpanFeatureFlags,
            overflowBehavior: .rejectNew
        )
    }

    var allEvaluations: [SentryFeatureFlagEvaluation] {
        state.withLock { $0.evaluations }
    }

    func add<Value: SentryFeatureFlagValue>(name: String, value: Value) {
        state.withLock { state in
            guard maxSize > 0 else {
                return
            }
            let evaluation = SentryFeatureFlagEvaluation(flag: name, result: value.asSentryFeatureFlagValue)
            if let existingIndex = state.indexesByFlag[evaluation.flag] {
                if overflowBehavior == .dropOldest, existingIndex != state.evaluations.count - 1 {
                    state.evaluations.remove(at: existingIndex)
                    state.evaluations.append(evaluation)
                    Self.rebuildIndexes(&state)
                } else if state.evaluations[existingIndex] != evaluation {
                    state.evaluations[existingIndex] = evaluation
                }
                return
            }

            if state.evaluations.count >= maxSize {
                switch overflowBehavior {
                case .dropOldest:
                    state.evaluations.removeFirst()
                    Self.rebuildIndexes(&state)
                case .rejectNew:
                    return
                }
            }

            state.indexesByFlag[evaluation.flag] = state.evaluations.count
            state.evaluations.append(evaluation)
        }
    }

    func removeAll() {
        state.withLock { state in
            state.evaluations.removeAll(keepingCapacity: true)
            state.indexesByFlag.removeAll(keepingCapacity: true)
        }
    }

    /// The serialized `flags` context, or `nil` when there are no evaluations.
    ///
    /// Returns the same instance until an evaluation's value or position changes, so a caller
    /// can detect a change without comparing contents:
    ///
    ///     if published === buffer.contextSnapshot { return } // nothing new to publish
    ///
    /// Keep the instance as an `NSDictionary`. Bridging it to a Swift dictionary and back can
    /// lose its identity.
    var contextSnapshot: NSDictionary? {
        state.withLock { state in
            if let snapshot = state.contextSnapshot { return snapshot }
            guard !state.evaluations.isEmpty else { return nil }
            let snapshot: NSDictionary = ["values": state.evaluations.map { $0.serializeForContext() }]
            state.contextSnapshot = snapshot
            return snapshot
        }
    }

    func serializeForContext() -> [String: Any]? {
        contextSnapshot as? [String: Any]
    }

    func serializeForSpanData() -> [String: Any] {
        return allEvaluations.reduce(into: [String: Any]()) { result, evaluation in
            result[evaluation.spanDataKey] = evaluation.result.serializedValue
        }
    }

    func copy() -> SentryFeatureFlagBuffer {
        return SentryFeatureFlagBuffer(
            maxSize: maxSize,
            overflowBehavior: overflowBehavior,
            evaluations: allEvaluations
        )
    }

    private static func rebuildIndexes(_ state: inout State) {
        state.indexesByFlag.removeAll(keepingCapacity: true)
        for (index, evaluation) in state.evaluations.enumerated() {
            state.indexesByFlag[evaluation.flag] = index
        }
    }
}
// swiftlint:enable missing_docs
