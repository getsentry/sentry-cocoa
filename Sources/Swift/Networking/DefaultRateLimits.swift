// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Parses HTTP responses from the Sentry server for rate limits and stores them
/// in memory. The server can communicate a rate limit either through the 429
/// status code with a "Retry-After" header or through any response with a custom
/// "X-Sentry-Rate-Limits" header. Rate limits are capped at 24 hours. This class
/// is thread safe.
@objc(SentryDefaultRateLimits) @_spi(Private)
public final class DefaultRateLimits: NSObject, RateLimits {

    /// As we always keep the longest rate limit, a single malformed or tampered response could
    /// otherwise stop the SDK from sending data until the process restarts.
    private static let maximumRateLimitDuration: TimeInterval = 24 * 60 * 60

    private let rateLimits: ConcurrentRateLimitsDictionary
    private let retryAfterHeaderParser: RetryAfterHeaderParser
    private let rateLimitParser: RateLimitParser
    private let currentDateProvider: SentryCurrentDateProvider
    private let dateUtil: SentryDateUtil

    init(
        retryAfterHeaderParser: RetryAfterHeaderParser,
        andRateLimitParser rateLimitParser: RateLimitParser,
        currentDateProvider: SentryCurrentDateProvider
    ) {
        self.rateLimits = ConcurrentRateLimitsDictionary()
        self.retryAfterHeaderParser = retryAfterHeaderParser
        self.rateLimitParser = rateLimitParser
        self.currentDateProvider = currentDateProvider
        self.dateUtil = SentryDateUtil(currentDateProvider: currentDateProvider)
        super.init()
    }

    @objc
    public func isRateLimitActive(_ category: SentryDataCategory) -> Bool {
        let categoryDate = rateLimits.getRateLimit(for: category)
        let allCategoriesDate = rateLimits.getRateLimit(for: .all)

        let isActiveForCategory = dateUtil.isInFuture(categoryDate)
        let isActiveForAllCategories = dateUtil.isInFuture(allCategoriesDate)

        return isActiveForCategory || isActiveForAllCategories
    }

    @objc
    public func update(_ response: HTTPURLResponse) {
        if let rateLimitsHeader = response.value(forHTTPHeaderFieldCaseInsensitive: "x-sentry-rate-limits") {
            let limits = rateLimitParser.parse(rateLimitsHeader)

            for (category, date) in limits {
                updateRateLimit(category, withDate: date)
            }
        } else if response.statusCode == 429 {
            let retryAfterHeaderDate = retryAfterHeaderParser.parse(
                response.value(forHTTPHeaderFieldCaseInsensitive: "retry-after")
            ) ?? currentDateProvider.date().addingTimeInterval(60)

            updateRateLimit(.all, withDate: retryAfterHeaderDate)
        }
    }

    private func updateRateLimit(_ category: SentryDataCategory, withDate newDate: Date) {
        let maximumDate = currentDateProvider.date().addingTimeInterval(Self.maximumRateLimitDuration)
        let cappedDate = min(newDate, maximumDate)

        let existingDate = rateLimits.getRateLimit(for: category)
        guard let longerRateLimitDate = SentryDateUtil.getMaximumDate(existingDate, andOther: cappedDate) else {
            return
        }
        rateLimits.addRateLimit(category, validUntil: longerRateLimitDate)
    }
}
// swiftlint:enable missing_docs
