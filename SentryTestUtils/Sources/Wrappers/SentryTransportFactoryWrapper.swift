#if SWIFT_PACKAGE
@_spi(Private) import SentrySwift
#else
@_spi(Private) import Sentry
#endif
import SentryTestUtilsObjC

extension TransportInitializer {
    @_spi(Private) @nonobjc public static func initTransports(
        _ options: Options,
        dateProvider: SentryCurrentDateProvider,
        sentryFileManager: SentryFileManager,
        rateLimitProvider: SentryRateLimitProvider,
        reachability: SentryReachability
    ) -> [Transport] {
        requireTestBridgeValue(initTransports(
            options as Any,
            dateProvider: dateProvider,
            sentryFileManager: sentryFileManager,
            rateLimitProvider: rateLimitProvider,
            reachability: reachability
        ))
    }
}
