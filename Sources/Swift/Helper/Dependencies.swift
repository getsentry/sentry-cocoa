// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

final class Dependencies {
    static let random: SentryRandomProtocol = SentryRandom()
    static let threadWrapper = SentryThreadWrapper()
    static let processInfoWrapper: SentryProcessInfoSource = ProcessInfo.processInfo
    static let infoPlistWrapper: SentryInfoPlistWrapperProvider = SentryInfoPlistWrapper()
    static let dispatchQueueWrapper = SentryDispatchQueueWrapper()
    static let notificationCenterWrapper: SentryNSNotificationCenterWrapper = NotificationCenter.default
    static let binaryImageCache = SentryBinaryImageCache(processInfoWrapper: processInfoWrapper)
    static let debugImageProvider = SentryDebugImageProvider()
    static let sysctlWrapper = SentrySysctl()
    static let dateProvider = SentryDefaultCurrentDateProvider()
    /// Created once per process, so the run ID stays the same when the SDK is started again.
    static let currentRun = SentryCurrentRun()
    static let objcRuntimeWrapper = SentryDefaultObjCRuntimeWrapper()
#if !os(watchOS) && !os(macOS) && !SENTRY_NO_UI_FRAMEWORK
    static let uiDeviceWrapper = SentryDefaultUIDeviceWrapper(queueWrapper: Dependencies.dispatchQueueWrapper)
#endif // !os(watchOS) && !os(macOS) && !SENTRY_NO_UI_FRAMEWORK
}
// swiftlint:enable missing_docs
