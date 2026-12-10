// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc(SentryObjCInternalSerializerApi) public final class SentryObjCInternalSerializerApi: NSObject {
    private let wrapped: Box<SentryInternalSerializerApi>

    internal init(_ wrapped: SentryInternalSerializerApi) {
        self.wrapped = Box(wrapped)
    }

    @objc public func serializeScope(_ scope: SentryObjCScope) -> [String: Any] {
        wrapped.value.serialize(scope: scope.wrapped)
    }

    @objc public func serializeDebugImage(_ debugImage: SentryObjCDebugImage) -> [String: Any] {
        wrapped.value.serialize(debugImage: debugImage.wrapped)
    }

    @objc public func serializeEvent(_ event: SentryObjCEvent) -> [String: Any] {
        wrapped.value.serialize(event: event.wrapped)
    }
}
// swiftlint:enable missing_docs
