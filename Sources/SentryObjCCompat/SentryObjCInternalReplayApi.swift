// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK && (os(iOS) || os(tvOS) || os(visionOS))

@objc(SentryObjCInternalReplayApi) public final class SentryObjCInternalReplayApi: NSObject {
    private let wrapped: Box<SentryInternalReplayApi>

    internal init(_ wrapped: SentryInternalReplayApi) {
        self.wrapped = Box(wrapped)
    }

    @objc public func start() {
        wrapped.value.start()
    }

    @objc public func startBuffering() {
        wrapped.value.startBuffering()
    }

    @objc public func pause() {
        wrapped.value.pause()
    }

    @objc public func resume() {
        wrapped.value.resume()
    }

    @objc public func pauseTouchTracking() {
        wrapped.value.pauseTouchTracking()
    }

    @objc public func resumeTouchTracking() {
        wrapped.value.resumeTouchTracking()
    }

    @objc public func flush() {
        wrapped.value.flush()
    }

    @objc public func stop() {
        wrapped.value.stop()
    }

    @objc public func capture() -> Bool {
        wrapped.value.capture()
    }

    @objc public var replayId: String? {
        wrapped.value.replayId
    }

    @objc public func addIgnoreClasses(_ classes: [AnyClass]) {
        wrapped.value.addIgnoreClasses(classes)
    }

    @objc public func addRedactClasses(_ classes: [AnyClass]) {
        wrapped.value.addRedactClasses(classes)
    }

    @objc public func setIgnoreContainerClass(_ containerClass: AnyClass) {
        wrapped.value.setIgnoreContainerClass(containerClass)
    }

    @objc public func setRedactContainerClass(_ containerClass: AnyClass) {
        wrapped.value.setRedactContainerClass(containerClass)
    }

    @objc public func setTags(_ tags: [String: Any]) {
        wrapped.value.setTags(tags)
    }

    @objc public func registerTraceId(_ traceId: SentryObjCId) {
        wrapped.value.registerTraceId(traceId.wrapped)
    }
}

#endif
// swiftlint:enable missing_docs
