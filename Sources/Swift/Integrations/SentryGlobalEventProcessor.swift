// swiftlint:disable missing_docs
@_spi(Private) public typealias SentryEventProcessor = (Event) -> Event?

@_spi(Private) @objc public final class SentryGlobalEventProcessor: NSObject {
    
    var processors = [SentryEventProcessor]()
    var acceptedEventHandlers = [(Event) -> Void]()

    @objc(addEventProcessor:) public func add(_ newProcessor: @escaping SentryEventProcessor) {
        processors.append(newProcessor)
    }
    
    @objc @discardableResult public func reportAll(_ event: Event) -> Event? {
        var mutableEvent = event
        for processor in processors {
            if let newEvent = processor(mutableEvent) {
                mutableEvent = newEvent
            } else {
                return nil
            }
        }
        return mutableEvent
    }

    /// Adds a handler for events that passed all filters, including `beforeSend` and sampling, and
    /// that the SDK is about to send. Use it instead of an event processor for side effects that must
    /// not happen for dropped events, such as capturing a replay. Handlers can modify the event but
    /// can't drop it.
    func addAcceptedEventHandler(_ handler: @escaping (Event) -> Void) {
        acceptedEventHandlers.append(handler)
    }

    func reportAccepted(_ event: Event) {
        acceptedEventHandlers.forEach { $0(event) }
    }
}
// swiftlint:enable missing_docs
