// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

@_spi(Private) @objc public final class SentryEnvelopeHeader: NSObject {
    /**
     * Initializes an @c SentryEnvelopeHeader object with the specified eventId.
     * @note Sets the @c sdkInfo from @c SentryMeta.
     * @param eventId The identifier of the event. Can be nil if no event in the envelope or attachment
     * related to event.
     */
    convenience init(id eventId: SentryId?) {
        self.init(id: eventId, traceContext: nil)
    }
    
    /**
     * Initializes a @c SentryEnvelopeHeader object with the specified @c eventId and @c traceContext.
     * @param eventId The identifier of the event. Can be @c nil if no event in the envelope or
     * attachment related to event.
     * @param traceContext Current trace state.
     */
    @objc public convenience init(id eventId: SentryId?, traceContext: TraceContext?) {
        self.init(id: eventId, sdkInfo: SentrySdkInfo.global(), traceContext: traceContext)
    }
    
    /**
     * Initializes a @c SentryEnvelopeHeader object with the specified @c eventId, @c skdInfo and
     * @c traceContext. It is recommended to use @c initWithId:traceContext: because it sets the
     * @c sdkInfo for you.
     * @param eventId The identifier of the event. Can be @c nil if no event in the envelope or
     * attachment related to event.
     * @param sdkInfo Describes the Sentry SDK. Can be @c nil for backwards compatibility. New
     * instances should always provide a version.
     * @param traceContext Current trace state.
     */
    init(id eventId: SentryId?, sdkInfo: SentrySdkInfo?, traceContext: TraceContext?) {
        self.eventId = eventId
        self.sdkInfo = sdkInfo
        self.traceContext = traceContext
    }

    @objc public convenience init(id eventId: SentryId?, sdkInfo: [AnyHashable: Any]?) {
        let info = sdkInfo.map { SentrySdkInfo(dict: $0) } ?? SentrySdkInfo.global()
        self.init(id: eventId, sdkInfo: info, traceContext: nil)
    }

    @objc public static func empty() -> Self {
        Self(id: nil, traceContext: nil)
    }
    
    /**
     * The event identifier, if available.
     * An event id exists if the envelope contains an event or items within it are related. i.e
     * Attachments
     */
    @objc public let eventId: SentryId?
    let sdkInfo: SentrySdkInfo?
    @objc public let traceContext: TraceContext?
    
    /**
     * The timestamp when the event was sent from the SDK as string in RFC 3339 format. Used
     * for clock drift correction of the event timestamp. The time zone must be UTC.
     *
     * The timestamp should be generated as close as possible to the transmision of the event,
     * so that the delay between sending the envelope and receiving it on the server-side is
     * minimized.
     */
    @objc public var sentAt: Date?
}
// swiftlint:enable missing_docs
