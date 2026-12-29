internal import _SentryPrivate
import Foundation

extension Scope {
    func applySpan(_ span: Span?, to event: Event) {
        var context = event.context ?? Contexts()
        let previousTraceId = context.trace?.traceId
        if event.type == SentryEnvelopeItemTypes.transaction, let transaction = event as? Transaction {
            // Transaction capture is asynchronous, so the scope may no longer hold its tracer.
            context.trace = Contexts.Trace(transaction.trace.serialize())
        } else {
            context.trace = buildTraceContext(span)
        }
        event.context = context

        guard event.type != SentryEnvelopeItemTypes.transaction else { return }

        let updatedTraceId = context.trace?.traceId
        if let tracer = SentryTracer.getTracer(span) {
            event.transaction = tracer.transactionContext.name
        } else if span != nil, previousTraceId != nil, previousTraceId != updatedTraceId {
            event.transaction = nil
        }
    }

    func buildTraceContext(_ span: Span?) -> Contexts.Trace {
        // Public spans no longer require the SDK's internal serialization contract.
        guard let serializable = span as? SentryInternalSerializable else {
            return propagationContext.traceContextForEvent()
        }
        var trace = Contexts.Trace(serializable.serialize())
        // Unfinished spans on the scope usually have no status. Default the trace context to OK
        // so it is not reported as undefined. Finishing a span still sets its own status.
        if trace.status == nil {
            trace.status = SentrySpanStatus.ok.name
        }
        return trace
    }

    func setContext<Entry: SentryContextEntry>(_ entry: Entry, name: Contexts.Name) {
        setContext(value: entry.dictionary, key: name.rawValue)
    }

    /// Must be called while synchronized on `contextLock`.
    func updateFeatureFlagsContextLocked() {
        contextStorage.flags = featureFlagBuffer.contextFlags()
        let contextCopy = contextStorage
        notifyObservers { $0.setContext(contextCopy) }
    }

    func observerSnapshot() -> [SentryScopeObserver] {
        observerStorage.withLock { $0 }
    }

    func notifyObservers(_ body: (SentryScopeObserver) -> Void) {
        for observer in observerSnapshot() {
            body(observer)
        }
    }

    func stringDictionary(_ dictionary: NSMutableDictionary) -> [String: String] {
        dictionary.copy() as? [String: String] ?? [:]
    }

    func anyDictionary(_ dictionary: NSMutableDictionary) -> [String: Any] {
        dictionary.copy() as? [String: Any] ?? [:]
    }

    func stringArray(_ array: NSMutableArray) -> [String] {
        array.copy() as? [String] ?? []
    }

    func objects<T>(of type: T.Type, in array: NSMutableArray) -> [T] {
        array.compactMap { $0 as? T }
    }
}
