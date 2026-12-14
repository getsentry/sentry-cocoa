import Foundation

// swiftlint:disable missing_docs

// Keep in sync with the default of Options.maxFeatureFlags.
let defaultMaxScopeFeatureFlags = 100
private let maxSpanFeatureFlags = 10

final class SentryFeatureFlagBuffer {
    /// A missing cache means observers may be out of sync. A cached nil means they
    /// already received a context without flags.
    private struct CachedContext {
        let flags: NSDictionary?
    }

    private struct State {
        var evaluations: [SentryFeatureFlagEvaluation] {
            didSet { cachedContext = nil }
        }
        var indexesByFlag: [String: Int]
        var cachedContext: CachedContext?
        var notificationsInFlight = 0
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

    /// Returns whether observers need a context update. Repeated evaluations of the
    /// newest flag can skip both serialization and the crash and watchdog writes.
    /// The caller holds the scope's context lock through notification.
    func updateContextIfNeeded(in context: NSMutableDictionary) -> Bool {
        // Direct SPI writes can replace the entry without notifying observers. Compare the
        // original objects, since bridging through a Swift dictionary can lose identity.
        let current = context["flags"] as AnyObject?
        let update = state.withLock { state -> CachedContext? in
            if let cached = state.cachedContext, cached.flags === current { return nil }

            let next = CachedContext(flags: Self.serializeForContext(state.evaluations) as NSDictionary?)
            state.cachedContext = next
            return next
        }
        guard let update else { return false }
        context["flags"] = update.flags
        return true
    }

    /// Forces the next evaluation to notify observers without discarding any flags.
    func invalidateContextCache() {
        state.withLock { $0.cachedContext = nil }
    }

    /// A generic context write may have replaced the flags before observers are notified.
    func withContextNotification(in context: NSMutableDictionary, notify: () -> Void) {
        trackNotification(context: context, notify: notify)
    }

    /// Invalidate both the existing cache and any updates published while observers clear.
    func withContextCacheInvalidated(_ clearObservers: () -> Void) {
        trackNotification(context: nil, notify: clearObservers)
    }

    private func trackNotification(context: NSDictionary?, notify: () -> Void) {
        let sentFlags = context?["flags"] as AnyObject?
        state.withLock { state in
            state.notificationsInFlight += 1
            // Clearing observers is different from publishing a context without flags.
            if context == nil || state.cachedContext?.flags !== sentFlags {
                state.cachedContext = nil
            }
        }

        notify()

        // An older notification can still overwrite this one. Invalidate before it
        // resumes, but allow a callback to repeat its own value without recursing.
        state.withLock { state in
            state.notificationsInFlight -= 1
            if state.notificationsInFlight > 0 {
                state.cachedContext = nil
            }
        }
    }

    func serializeForContext() -> [String: Any]? {
        Self.serializeForContext(allEvaluations)
    }

    private static func serializeForContext(_ evaluations: [SentryFeatureFlagEvaluation]) -> [String: Any]? {
        guard !evaluations.isEmpty else { return nil }
        return ["values": evaluations.map { $0.serializeForContext() }]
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
