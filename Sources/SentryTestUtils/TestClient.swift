@_spi(Private) @testable import Sentry
import _SentryPrivate
import Foundation
import SentryTestUtilsObjC
import XCTest

// swiftlint:disable type_body_length
/// Test targets subclass this through `@testable import SentryTestUtils`, e.g. to override
/// `getTelemetryProcessor()`.
@_spi(Private) public class TestClient: SentryClient {

    public init?(options: Options) {
        let fileManager: TestFileManager
        do {
            fileManager = try TestFileManager(
                options: options,
                dateProvider: TestCurrentDateProvider(),
                dispatchQueueWrapper: TestSentryDispatchQueueWrapper()
            )
        } catch {
            XCTFail("TestClient.init: Failed to create TestFileManager: \(error)")
            return nil
        }

        super.init(
            options: options,
            dateProvider: TestCurrentDateProvider(),
            transportAdapter: TestTransportAdapter(transports: [TestTransport()], options: options),
            fileManager: fileManager,
            threadInspector: SentryDefaultThreadInspector(options: options),
            debugImageProvider: SentryDependencyContainer.sharedInstance().debugImageProvider,
            random: SentryDependencyContainer.sharedInstance().random,
            locale: Locale.autoupdatingCurrent,
            timezone: Calendar.autoupdatingCurrent.timeZone,
            eventContextEnricher: SentryDependencyContainer.sharedInstance().eventContextEnricher,
            binaryImageCache: SentryDependencyContainer.sharedInstance().binaryImageCache,
            dispatchQueueWrapper: TestSentryDispatchQueueWrapper(),
            currentScopeStorage: SentryDependencyContainer.sharedInstance().currentScopeStorage
        )
    }

    // Without this override we get a fatal error: use of unimplemented initializer
    // see https://stackoverflow.com/questions/28187261/ios-swift-fatal-error-use-of-unimplemented-initializer-init
    public override init(
        options: Options,
        dateProvider: SentryCurrentDateProvider,
        transportAdapter: SentryTransportAdapter,
        fileManager: SentryFileManager,
        threadInspector: SentryDefaultThreadInspector,
        debugImageProvider: SentryDebugImageProvider,
        random: SentryRandomProtocol,
        locale: Locale,
        timezone: TimeZone,
        eventContextEnricher: SentryEventContextEnricher,
        binaryImageCache: SentryBinaryImageCache,
        dispatchQueueWrapper: SentryDispatchQueueWrapper,
        currentScopeStorage: SentryCurrentScopeStorage
    ) {
        super.init(
            options: options,
            dateProvider: dateProvider,
            transportAdapter: transportAdapter,
            fileManager: fileManager,
            threadInspector: threadInspector,
            debugImageProvider: debugImageProvider,
            random: random,
            locale: locale,
            timezone: timezone,
            eventContextEnricher: eventContextEnricher,
            binaryImageCache: binaryImageCache,
            dispatchQueueWrapper: dispatchQueueWrapper,
            currentScopeStorage: currentScopeStorage
        )
    }

    @_spi(Private)
    public var captureSessionInvocations = Invocations<SentrySession>()
    @_spi(Private)
    public override func capture(session: SentrySession) {
        captureSessionInvocations.record(session)
    }

    public var captureEventInvocations = Invocations<Event>()
    public override func capture(event: Event) -> SentryId {
        captureEventInvocations.record(event)
        return event.eventId
    }

    @_spi(Private) public var captureEventWithScopeInvocations = Invocations<(event: Event, scope: Scope, additionalEnvelopeItems: [SentryEnvelopeItem])>()
    @_spi(Private) public override func capture(event: Event, scope: Scope, additionalEnvelopeItems: [SentryEnvelopeItem]) -> SentryId {
        captureEventWithScopeInvocations.record((event, scope, additionalEnvelopeItems))
        return event.eventId
    }

    public var captureEventWithScopeAndHintInvocations = Invocations<(event: Event, scope: Scope, hint: Hint?)>()
    public override func capture(event: Event, scope: Scope, hint: Hint?) -> SentryId {
        // Also recorded as a capture with scope, so assertions don't depend on whether the
        // captured event came with a hint.
        captureEventWithScopeInvocations.record((event, scope, []))
        captureEventWithScopeAndHintInvocations.record((event, scope, hint))
        return event.eventId
    }

    var captureMessageInvocations = Invocations<String>()
    public override func capture(message: String) -> SentryId {
        self.captureMessageInvocations.record(message)
        return SentryId()
    }

    public var captureMessageWithScopeInvocations = Invocations<(message: String, scope: Scope)>()
    public override func capture(message: String, scope: Scope) -> SentryId {
        captureMessageWithScopeInvocations.record((message, scope))
        return SentryId()
    }

    public var captureMessageWithScopeAttachAllThreadsInvocations = Invocations<(message: String, scope: Scope, attachAllThreads: NSNumber?)>()
    public override func capture(message: String, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        super.capture(message: message, scope: scope, attachAllThreads: attachAllThreads)
        captureMessageWithScopeAttachAllThreadsInvocations.record((message, scope, attachAllThreads))
        return SentryId()
    }

    public var captureErrorInvocations = Invocations<Error>()
    public override func capture(error: Error) -> SentryId {
        super.capture(error: error)

        captureErrorInvocations.record(error)
        return SentryId()
    }

    public var captureErrorWithScopeInvocations = Invocations<(error: Error, scope: Scope)>()
    public override func capture(error: Error, scope: Scope) -> SentryId {
        super.capture(error: error, scope: scope)

        captureErrorWithScopeInvocations.record((error, scope))
        return SentryId()
    }

    public var captureErrorWithScopeAttachAllThreadsInvocations = Invocations<(error: Error, scope: Scope, attachAllThreads: NSNumber?)>()
    public override func capture(error: Error, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        super.capture(error: error, scope: scope, attachAllThreads: attachAllThreads)

        captureErrorWithScopeAttachAllThreadsInvocations.record((error, scope, attachAllThreads))
        return SentryId()
    }

    var captureExceptionInvocations = Invocations<NSException>()
    public override func capture(exception: NSException) -> SentryId {
        super.capture(exception: exception)

        captureExceptionInvocations.record(exception)
        return SentryId()
    }

    public var captureExceptionWithScopeInvocations = Invocations<(exception: NSException, scope: Scope)>()
    public override func capture(exception: NSException, scope: Scope) -> SentryId {
        super.capture(exception: exception, scope: scope)

        captureExceptionWithScopeInvocations.record((exception, scope))
        return SentryId()
    }

    public var captureExceptionWithScopeAttachAllThreadsInvocations = Invocations<(exception: NSException, scope: Scope, attachAllThreads: NSNumber?)>()
    public override func capture(exception: NSException, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        super.capture(exception: exception, scope: scope, attachAllThreads: attachAllThreads)
        captureExceptionWithScopeAttachAllThreadsInvocations.record((exception, scope, attachAllThreads))
        return SentryId()
    }

    @_spi(Private) public var captureEventIncrementingSessionErrorCountInvocations = Invocations<(event: Event, scope: Scope)>()
    @_spi(Private) public override func captureEventIncrementingSessionErrorCount(_ event: Event, with scope: Scope) -> SentryId {
        super.captureEventIncrementingSessionErrorCount(event, with: scope)

        captureEventIncrementingSessionErrorCountInvocations.record((event, scope))
        return SentryId()
    }

    public var captureFatalEventInvocations = Invocations<(event: Event, scope: Scope)>()
    public override func captureFatalEvent(_ event: Event, with scope: Scope) -> SentryId {
        captureFatalEventInvocations.record((event, scope))
        return SentryId()
    }

    @_spi(Private)
    public var captureFatalEventWithSessionInvocations = Invocations<(event: Event, session: SentrySession, scope: Scope)>()
    @_spi(Private)
    public override func captureFatalEvent(_ event: Event, with session: SentrySession, with scope: Scope) -> SentryId {
        captureFatalEventWithSessionInvocations.record((event, session, scope))
        return SentryId()
    }

    public var saveCrashTransactionInvocations = Invocations<(event: Event, scope: Scope)>()
    public override func saveCrashTransaction(transaction: Transaction, scope: Scope) {
        saveCrashTransactionInvocations.record((transaction, scope))
    }

    public var captureFeedbackInvocations = Invocations<(SentryFeedback, Scope)>()
    public override func capture(feedback: SentryFeedback, scope: Scope) {
        captureFeedbackInvocations.record((feedback, scope))
    }

    public var captureSerializedFeedbackInvocations = Invocations<(String, Scope)>()
    public override func captureSerializedFeedback(_ serializedFeedback: [String: Any], withEventId feedbackEventId: String, attachments: [Attachment], scope: Scope) {
        captureSerializedFeedbackInvocations.record((feedbackEventId, scope))
    }

    @_spi(Private) public var captureEnvelopeInvocations = Invocations<SentryEnvelope>()
    @_spi(Private) public override func capture(envelope: SentryEnvelope) {
        captureEnvelopeInvocations.record(envelope)
    }

    @_spi(Private) public var storedEnvelopeInvocations = Invocations<SentryEnvelope>()
    @_spi(Private) public override func store(_ envelope: SentryEnvelope) {
        storedEnvelopeInvocations.record(envelope)
    }

    @_spi(Private) public var recordLostEvents = Invocations<(category: SentryDataCategory, reason: SentryDiscardReason)>()
    @_spi(Private) public override func recordLostEvent(_ category: SentryDataCategory, reason: SentryDiscardReason) {
        recordLostEvents.record((category, reason))
    }

    @_spi(Private) public var recordLostEventsWithQauntity = Invocations<(category: SentryDataCategory, reason: SentryDiscardReason, quantity: UInt)>()
    @_spi(Private) public override func recordLostEvent(_ category: SentryDataCategory, reason: SentryDiscardReason, quantity: UInt) {
        recordLostEventsWithQauntity.record((category, reason, quantity))
    }

    public var flushInvocations = Invocations<TimeInterval>()
    public override func flush(timeout: TimeInterval) {
        flushInvocations.record(timeout)
    }

    public var captureLogInvocations = Invocations<(log: SentryLog, scope: Scope)>()
    public override func _swiftCaptureLog(_ log: NSObject, with scope: Scope) {
        if let castLog = log as? SentryLog {
            captureLogInvocations.record((castLog, scope))
        }
    }
}
// swiftlint:enable type_body_length
