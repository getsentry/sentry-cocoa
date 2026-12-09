// swiftlint:disable missing_docs
internal import Sentry
import Foundation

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
