// swiftlint:disable missing_docs
internal import Sentry
import Foundation

/// The trace the SDK continues when no span is bound to the scope.
///
/// Events, logs, and outgoing requests captured without an active span use this trace, so they
/// stay connected to each other. Read it from ``Scope/propagationContext``.
@objc(SentryObjCPropagationContext) public final class SentryObjCPropagationContext: NSObject {
    internal let wrapped: SentryPropagationContext

    internal init(_ wrapped: SentryPropagationContext) {
        self.wrapped = wrapped
    }

    @objc public var traceId: SentryObjCId {
        SentryObjCId(wrapped.traceId)
    }

    @objc public var spanId: SentryObjCSpanId {
        SentryObjCSpanId(wrapped.spanId)
    }
}

// swiftlint:enable missing_docs
