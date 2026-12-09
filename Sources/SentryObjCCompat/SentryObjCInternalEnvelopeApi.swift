// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
@_spi(Private) internal import SentrySwift
#else
@_spi(Private) internal import Sentry
#endif
import Foundation

@objc(SentryObjCInternalEnvelopeApi) public final class SentryObjCInternalEnvelopeApi: NSObject {
    internal let wrapped: Box<SentryInternalEnvelopeApi>

    internal init(_ wrapped: SentryInternalEnvelopeApi) {
        self.wrapped = Box(wrapped)
    }

    @objc public func store(_ envelope: SentryObjCEnvelope) {
        wrapped.value.store(envelope.wrapped)
    }

    @objc public func capture(_ envelope: SentryObjCEnvelope) {
        wrapped.value.capture(envelope.wrapped)
    }

    @objc public func captureNonTerminating(_ envelope: SentryObjCEnvelope) {
        wrapped.value.captureNonTerminating(envelope.wrapped)
    }

    @objc public func updateSessionForDroppedEventNonTerminating(_ unhandled: Bool) {
        wrapped.value.updateSessionForDroppedEventNonTerminating(unhandled: unhandled)
    }

    @objc public func deserializeFrom(_ data: Data) -> SentryObjCEnvelope? {
        guard let envelope = wrapped.value.deserialize(from: data) else { return nil }
        return SentryObjCEnvelope(envelope)
    }
}
// swiftlint:enable missing_docs
