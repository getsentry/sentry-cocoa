// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Provides stack trace creation for hybrid SDKs.
public struct SentryInternalStacktraceApi {

    typealias Dependencies = HubProvider

    private let hub: Hub

    init(dependencies: Dependencies) {
        self.hub = dependencies.hub
    }

    /// Creates a stack trace from return addresses, such as `NSException.callStackReturnAddresses`.
    ///
    /// The frames contain the instruction address, the binary image and whether they are in-app, using
    /// the `inAppIncludes` of the current SDK options. They have no function names, because Sentry
    /// symbolicates them.
    ///
    /// - Parameter addresses: The return addresses, ordered from the youngest to the oldest call.
    /// - Returns: The stack trace, or `nil` if `addresses` is empty.
    public func fromReturnAddresses(_ addresses: [UInt64]) -> SentryStacktrace? {
        guard !addresses.isEmpty else { return nil }
        return sentryDefaultThreadInspectorCreateStacktraceBuilder(hub.options.inAppIncludes)
            .buildStackTrace(fromAddresses: addresses.map { NSNumber(value: $0) })
    }
}
// swiftlint:enable missing_docs
