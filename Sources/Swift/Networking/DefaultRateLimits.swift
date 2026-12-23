// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Parses HTTP responses from the Sentry server for rate limits and stores them
/// in memory. The server can communicate a rate limit either through the 429
/// status code with a "Retry-After" header or through any response with a custom
/// "X-Sentry-Rate-Limits" header. This class is thread safe.
@objc(SentryDefaultRateLimits) @_spi(Private)
public final class DefaultRateLimits: NSObject, RateLimits {

    private let rateLimits: ConcurrentRateLimitsDictionary
    private let retryAfterHeaderParser: RetryAfterHeaderParser
    private let rateLimitParser: RateLimitParser
    private let currentDateProvider: SentryCurrentDateProvider
    private let dateUtil: SentryDateUtil

    @objc
    public init(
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

    convenience init(currentDateProvider: SentryCurrentDateProvider) {
        self.init(
            retryAfterHeaderParser: RetryAfterHeaderParser(httpDateParser: HttpDateParser(), currentDateProvider: currentDateProvider),
            andRateLimitParser: RateLimitParser(currentDateProvider: currentDateProvider),
            currentDateProvider: currentDateProvider
        )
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
        let existingDate = rateLimits.getRateLimit(for: category)
        guard let longerRateLimitDate = SentryDateUtil.getMaximumDate(existingDate, andOther: newDate) else {
            return
        }
        rateLimits.addRateLimit(category, validUntil: longerRateLimitDate)
    }
}
// swiftlint:enable missing_docs
