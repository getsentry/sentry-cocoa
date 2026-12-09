#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import Foundation
import SentryTestUtilsObjC
import XCTest

public class TestHub: SentryTestHubWrapper {

    public convenience init(testClient: TestClient?, scope: Scope?) {
        self.init(client: testClient, andScope: scope)
    }

    public var startSessionInvocations: Int = 0
    public var closeCachedSessionInvocations: Int = 0
    public var endSessionTimestamp: Date?
    public var closeCachedSessionTimestamp: Date?

    public override func startSession() {
        startSessionInvocations += 1
    }
    
    public func setTestSession() {
        wrapper_setSession(SentrySession(releaseName: "Test Release", distinctId: "123"))
    }
    
    public override func closeCachedSession(withTimestamp timestamp: Date?) {
        closeCachedSessionTimestamp = timestamp
        closeCachedSessionInvocations += 1
    }
    
    public override func endSession(withTimestamp timestamp: Date) {
        endSessionTimestamp = timestamp
    }
    
    public var sentFatalEvents = Invocations<Event>()
    public override func captureFatalEvent(_ event: Any) {
        guard let event = event as? Event else {
            XCTFail("TestHub.captureFatalEvent: Expected Event, got \(type(of: event))")
            return
        }
        sentFatalEvents.record(event)
    }
    
    public var sentFatalEventsWithScope = Invocations<(event: Event, scope: Scope)>()
    public override func captureFatalEvent(_ event: Any, with scope: Any) {
        guard let event = event as? Event else {
            XCTFail("TestHub.captureFatalEvent: Expected Event, got \(type(of: event))")
            return
        }
        guard let scope = scope as? Scope else {
            XCTFail("Expected Scope, got \(type(of: scope))")
            return
        }
        sentFatalEventsWithScope.record((event, scope))
    }
    
    @_spi(Private) public var capturedEventsWithScopes = Invocations<(event: Event, scope: Scope, additionalEnvelopeItems: [SentryEnvelopeItem])>()
    public override func wrapper_capture(event: Any, scope: Any, additionalEnvelopeItems: [Any]) -> SentryId {
        guard let event = event as? Event else {
            XCTFail("TestHub.wrapper_capture: Expected Event, got \(type(of: event))")
            return SentryId.empty
        }
        guard let scope = scope as? Scope else {
            XCTFail("Expected Scope, got \(type(of: scope))")
            return SentryId()
        }
        guard let additionalEnvelopeItems = additionalEnvelopeItems as? [SentryEnvelopeItem] else {
            XCTFail("TestHub.wrapper_capture: Expected [SentryEnvelopeItem], got \(additionalEnvelopeItems.map { type(of: $0) })")
            return event.eventId
        }
        self.capturedEventsWithScopes.record((event, scope, additionalEnvelopeItems))
        return event.eventId
    }

    @_spi(Private) public var capturedErrorEvents = Invocations<Event>()
    @_spi(Private) public var capturedErrorHints = Invocations<Hint>()
    public override func captureErrorEvent(event: Any) -> SentryId {
        guard let event = event as? Event else {
            XCTFail("TestHub.captureErrorEvent: Expected Event, got \(type(of: event))")
            return SentryId.empty
        }
        self.capturedErrorEvents.record((event))

        return event.eventId
    }

    public override func captureErrorEvent(_ event: Any, withHint hint: Any?) -> SentryId {
        guard let event = event as? Event else {
            XCTFail("TestHub.captureErrorEvent: Expected Event, got \(type(of: event))")
            return SentryId.empty
        }
        self.capturedErrorEvents.record(event)
        if let hint = hint as? Hint {
            self.capturedErrorHints.record(hint)
        }
        return event.eventId
    }

    public var capturedTransactionsWithScope = Invocations<(transaction: [String: Any], scope: Scope)>()
    public override func wrapper_capture(transaction: Any, with scope: Any) {
        guard let scope = scope as? Scope else {
            XCTFail("Expected Scope, got \(type(of: scope))")
            return
        }
        guard let transaction = transaction as? Transaction else {
            XCTFail("TestHub.wrapper_capture(transaction:with:): Expected Transaction, got \(type(of: transaction))")
            return
        }
        capturedTransactionsWithScope.record((transaction.serialize(), scope))
    }
    
    public var onReplayCapture: (() -> Void)?
    @_spi(Private) public var capturedReplayRecordingVideo = Invocations<(replay: SentryReplayEvent, recording: SentryReplayRecording, video: URL)>()
    
    @_spi(Private) public override func captureReplayEvent(_ replayEvent: Any, replayRecording: Any, video videoURL: URL) {
        capturedReplayRecordingVideo.record((replayEvent as! SentryReplayEvent, replayRecording as! SentryReplayRecording, videoURL))
        onReplayCapture?()
    }
#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK    
#if os(iOS) || os(tvOS)
    public var mockReplayId: String?
    public override func getSessionReplayId() -> String? {
        return mockReplayId
    }
#endif
#endif
}
