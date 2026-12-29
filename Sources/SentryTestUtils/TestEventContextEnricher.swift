@_spi(Private) @testable import Sentry
import Foundation

@_spi(Private) public class TestEventContextEnricher: SentryEventContextEnricher {
    public init() {}

    public var enrichWithAppStateInvocations = Invocations<Contexts>()
    public var enrichWithAppStateReturnValue: Contexts?

    public func enrichWithAppState(_ contexts: Contexts) -> Contexts {
        enrichWithAppStateInvocations.record(contexts)
        return enrichWithAppStateReturnValue ?? contexts
    }
}
