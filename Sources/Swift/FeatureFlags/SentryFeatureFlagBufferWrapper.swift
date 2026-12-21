// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

// Objective-C scope and span internals use this bridge to the pure Swift buffer.
// Keep the context cache and its synchronization in SentryFeatureFlagBuffer.
@_spi(Private)
@objc(SentryFeatureFlagBufferWrapper)
public final class SentryFeatureFlagBufferWrapper: NSObject {
    private let buffer: SentryFeatureFlagBuffer

    private init(buffer: SentryFeatureFlagBuffer) {
        self.buffer = buffer
        super.init()
    }

    @objc
    public static func scopeBuffer() -> SentryFeatureFlagBufferWrapper {
        scopeBuffer(maxSize: defaultMaxScopeFeatureFlags)
    }

    /// Creates a scope buffer retaining at most `maxSize` unique evaluations.
    /// `SentryScope` passes `Options.maxFeatureFlags` here.
    @objc
    public static func scopeBuffer(maxSize: Int) -> SentryFeatureFlagBufferWrapper {
        SentryFeatureFlagBufferWrapper(buffer: SentryFeatureFlagBuffer.scopeBuffer(maxSize: maxSize))
    }

    @objc
    public static func spanBuffer() -> SentryFeatureFlagBufferWrapper {
        SentryFeatureFlagBufferWrapper(buffer: SentryFeatureFlagBuffer.spanBuffer())
    }

    @objc(updateContextIfNeededIn:)
    public func updateContextIfNeeded(in context: NSMutableDictionary) -> Bool {
        buffer.updateContextIfNeeded(in: context)
    }

    @objc
    public func invalidateContextCache() {
        buffer.invalidateContextCache()
    }

    @objc(withContextNotificationIn:notify:)
    public func withContextNotification(in context: NSMutableDictionary, notify: () -> Void) {
        buffer.withContextNotification(in: context, notify: notify)
    }

    @objc
    public func withContextCacheInvalidated(_ clearObservers: () -> Void) {
        buffer.withContextCacheInvalidated(clearObservers)
    }

    @objc
    public func add(name: String, result: Bool) {
        buffer.add(name: name, value: result)
    }

    @objc
    public func removeAll() {
        buffer.removeAll()
    }

    @objc
    public func copyBuffer() -> SentryFeatureFlagBufferWrapper {
        SentryFeatureFlagBufferWrapper(buffer: buffer.copy())
    }

    @objc
    public func serializeForContext() -> [String: Any]? {
        buffer.serializeForContext()
    }

    @objc
    public func serializeForSpanData() -> [String: Any] {
        buffer.serializeForSpanData()
    }
}
// swiftlint:enable missing_docs
