internal import _SentryPrivate

/// Provides metadata about the origin of an event or breadcrumb.
///
/// A hint flows alongside the event through the capture pipeline, giving ``Options/beforeSend``
/// and ``Options/beforeBreadcrumb`` callbacks access to the raw source material that produced
/// the event — such as the original `NSError` or `NSException` — and the list of attachments that will
/// be sent with it. ``Options/beforeSendTransaction`` receives the hint as well.
///
/// ## Thread Safety
/// All property access is guarded by a mutex. It is safe to read and write from any queue.
@objc(SentryHint)
@objcMembers
public final class Hint: NSObject {

    private struct State {
        var originalError: Error?
        var originalException: NSException?
        // Stores the wrapper instead of a `URLRequest`, so that setting a task's request doesn't
        // bridge it. The SDK never reads `urlRequest`; only user callbacks do.
        var urlRequest: SentryURLRequestWrapper?
        var httpResponse: HTTPURLResponse?
        var attachments: [Attachment] = []
        var isUnhandledException = false
        #if os(iOS) || os(macOS) || os(visionOS)
        var isMetricKitEvent = false
        #endif
        var extra: [String: Any] = [:]
    }

    private let state = SentryMutex(State())

    /// The original `Error` (typically an `NSError`) that triggered the event capture, if any.
    public var originalError: Error? {
        get { state.withLock { $0.originalError } }
        set { state.withLock { $0.originalError = newValue } }
    }

    /// The original `NSException` that triggered the event capture, if any.
    public var originalException: NSException? {
        get { state.withLock { $0.originalException } }
        set { state.withLock { $0.originalException = newValue } }
    }

    /// The `URLRequest` associated with the event or breadcrumb, if it originated from a network operation.
    public var urlRequest: URLRequest? {
        get { state.withLock { $0.urlRequest }?.request }
        set { state.withLock { $0.urlRequest = newValue.map(SentryURLRequestWrapper.init(request:)) } }
    }

    /// Sets ``urlRequest`` without copying the request until user code reads it.
    ///
    /// The network tracker passes a task's request here. Bridging that request to a `URLRequest`
    /// copies it, which races with threads that write protocol properties into it and can crash
    /// when the copy is released (#9307). Assigning `wrapper.request` to ``urlRequest`` would make
    /// that copy on CFNetwork's queue for every network event. Storing the wrapper defers it to
    /// the getter, which only runs when a `beforeSend` or `beforeBreadcrumb`
    /// callback reads ``urlRequest``.
    func setURLRequest(_ request: SentryURLRequestWrapper) {
        state.withLock { $0.urlRequest = request }
    }

    /// The `HTTPURLResponse` associated with the event or breadcrumb, if it originated from a network operation.
    public var httpResponse: HTTPURLResponse? {
        get { state.withLock { $0.httpResponse } }
        set { state.withLock { $0.httpResponse = newValue } }
    }

    /// The attachments that will be sent alongside the event.
    ///
    /// Before ``Options/beforeSend`` is invoked, the SDK pre-populates this list with the
    /// attachments that will be sent with the event, such as the scope's attachments. The list left
    /// in the hint when the callback returns is what the SDK sends, so attachments can be both
    /// added and removed in the callback.
    public var attachments: [Attachment] {
        get { state.withLock { $0.attachments } }
        set { state.withLock { $0.attachments = newValue } }
    }

    /// Whether the event contains an unhandled exception.
    ///
    /// An exception is unhandled when its mechanism has `handled` set to `false`. This is the case
    /// for crashes, and for other fatal app terminations the SDK reports, such as watchdog
    /// terminations. Use it in ``Options/beforeSend`` to tell such events apart from handled
    /// errors and messages.
    ///
    /// The SDK sets the value from the event right before it invokes ``Options/beforeSend``, so
    /// changing the event in the callback doesn't change it. It is always `false` for
    /// transactions and breadcrumbs.
    public var isUnhandledException: Bool {
        state.withLock { $0.isUnhandledException }
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    /// Whether the event was created from a MetricKit diagnostic, such as a hang, a CPU or disk
    /// write exception, or a crash that MetricKit reported.
    ///
    /// MetricKit delivers diagnostics after the fact, often in a later app run, so these events
    /// describe something that happened earlier. A watchdog termination that the SDK merged with
    /// a MetricKit diagnostic keeps its watchdog mechanism, so this is `false` for it.
    ///
    /// The SDK sets the value from the event right before it invokes ``Options/beforeSend``. It
    /// is always `false` for transactions and breadcrumbs. Available on iOS, Mac Catalyst, macOS
    /// and visionOS, the platforms where the SDK captures MetricKit diagnostics.
    public var isMetricKitEvent: Bool {
        state.withLock { $0.isMetricKitEvent }
    }
    #endif

    /// Sets the values the SDK derives from the event, such as ``isUnhandledException``.
    @_spi(Private) @objc(updateFromEvent:)
    public func update(from event: Event) {
        let isUnhandledException = event.exceptions?.contains { $0.mechanism?.handled?.boolValue == false } ?? false
        #if os(iOS) || os(macOS) || os(visionOS)
        let isMetricKitEvent = event.isMetricKitEvent()
        #endif
        state.withLock {
            $0.isUnhandledException = isUnhandledException
            #if os(iOS) || os(macOS) || os(visionOS)
            $0.isMetricKitEvent = isMetricKitEvent
            #endif
        }
    }

    public override init() {
        super.init()
    }

    /// Creates a hint pre-populated with the original error.
    @objc public convenience init(error: Error) {
        self.init()
        state.withLock { $0.originalError = error }
    }

    /// Creates a hint pre-populated with the original exception.
    @objc public convenience init(exception: NSException) {
        self.init()
        state.withLock { $0.originalException = exception }
    }

    // MARK: - Generic Key-Value Storage

    /// Stores an arbitrary value in the hint, accessible by key.
    @objc
    public func setHintValue(_ value: Any, forKey key: String) {
        state.withLock { $0.extra[key] = value }
    }

    /// Returns the value associated with the given key, or `nil` if not set.
    @objc
    public func hintValue(forKey key: String) -> Any? {
        state.withLock { $0.extra[key] }
    }

    /// Removes the value for the given key.
    @objc
    public func removeHintValue(forKey key: String) {
        state.withLock { _ = $0.extra.removeValue(forKey: key) }
    }
}
