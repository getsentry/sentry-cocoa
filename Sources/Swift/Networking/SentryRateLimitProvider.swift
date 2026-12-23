import Foundation

#if DEBUG // Test support.
/// Provides rate limits keyed by DSN.
@_spi(Private) @objc public protocol SentryRateLimitProvider {
    /// Returns the shared limiter for a DSN, creating one on first access.
    @objc(rateLimitsForDsn:dateProvider:)
    func rateLimits(for dsn: SentryDsn, dateProvider: SentryCurrentDateProvider) -> RateLimits
}

extension SentryDefaultRateLimitProvider: SentryRateLimitProvider {}
#else
/// Provides rate limits keyed by DSN.
@_spi(Private) public typealias SentryRateLimitProvider = SentryDefaultRateLimitProvider
#endif

/// Shares backoff between the transport and consumers such as Session Replay for the same DSN.
@_spi(Private) @objc public final class SentryDefaultRateLimitProvider: NSObject {
    private let rateLimitsByDSN = SentryMutex<[URL: RateLimits]>([:])

    /// Returns the shared limiter for a DSN, creating one on first access.
    @objc(rateLimitsForDsn:dateProvider:)
    public func rateLimits(for dsn: SentryDsn, dateProvider: SentryCurrentDateProvider) -> RateLimits {
        let url = dsn.url
        return rateLimitsByDSN.withLock { limits in
            if let existing = limits[url] {
                return existing
            }
            let rateLimits = DefaultRateLimits(currentDateProvider: dateProvider)
            limits[url] = rateLimits
            return rateLimits
        }
    }
}
