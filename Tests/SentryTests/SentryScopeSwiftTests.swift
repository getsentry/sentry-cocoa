@_spi(Private) import SentryTestUtils
// swiftlint:disable file_length
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

class SentryScopeSwiftTests: XCTestCase {

    private class Fixture {
        let user: User
        let breadcrumb: Breadcrumb
        let scope: Scope
        let date: Date
        let event: Event
        let transaction: Span
        
        let dist = "dist"
        let environment = "environment"
        let fingerprint = ["fingerprint"]
        let context = ["context": ["c": "a"]]
        let tags = ["key": "value"]
        let extra = ["key": "value"]
        let level = SentryLevel.info
        let ipAddress = "127.0.0.1"
        let transactionName = "Some Transaction"
        let transactionOperation = "Some Operation"
        let maxBreadcrumbs = 5

        init() {
            date = Date(timeIntervalSince1970: 10)
            
            user = User(userId: "id")
            user.email = "user@sentry.io"
            user.username = "user123"
            user.ipAddress = "127.0.0.1"
            user.name = "User"
            user.ipAddress = ipAddress
            
            let geo = Geo()
            geo.city = "Vienna"
            geo.countryCode = "at"
            geo.region = "Vienna"
            user.geo = geo
            user.data = ["some": ["data": "data", "date": date] as [String: Any]]

            breadcrumb = Breadcrumb()
            breadcrumb.level = SentryLevel.info
            breadcrumb.timestamp = date
            breadcrumb.type = "user"
            breadcrumb.message = "Clicked something"
            breadcrumb.setData(value: ["data": "data", "date": date] as [String: Any], key: "some")

            scope = Scope(maxBreadcrumbs: maxBreadcrumbs)
            scope.setUser(user)
            scope.setTag(value: tags["key"] ?? "", key: "key")
            scope.setExtra(value: extra["key"] ?? "", key: "key")
            scope.setDist(dist)

            scope.setEnvironment(environment)
            scope.setFingerprint(fingerprint)

            scope.setContext(value: context["context"] ?? ["": ""], key: "context")
            scope.setLevel(level)
            scope.addBreadcrumb(breadcrumb)
            
            scope.addAttachment(TestData.fileAttachment)
            
            scope.setAttribute(value: "my-value", key: "my-attribute-key")
            
            event = Event()
            event.message = SentryMessage(formatted: "message")
            
            transaction = sentrySpan(from: SentryTracer(transactionContext: TransactionContext(name: transactionName, operation: transactionOperation), hub: nil))
        }
        
        var observer: TestScopeObserver {
            return TestScopeObserver()
        }
        
        var dateAs8601String: String {
            sentry_toIso8601String(date as Date)
        }
    }
    
    private var fixture: Fixture!
    
    override func setUp() {
        super.setUp()
        fixture = Fixture()
    }

    private func serializeFeatureFlags(from scope: Scope) -> [String: Any]? {
        let context = scope.serialize()["context"] as? [String: Any]
        return contextEntry(context?["flags"])
    }

    private func serializeFeatureFlagValues(from scope: Scope) throws -> [[String: Any]] {
        let featureFlags = try XCTUnwrap(serializeFeatureFlags(from: scope))
        return try XCTUnwrap(featureFlags["values"] as? [[String: Any]])
    }

    private func crashFeatureFlagValues() throws -> [[String: Any]] {
        let json = try XCTUnwrap(sentrycrash_scopesync_getScope().pointee.context)
        let data = Data(String(cString: json).utf8)
        let context = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        return try XCTUnwrap(context["flags"]?["values"] as? [[String: Any]])
    }

    private func featureFlagValues(from event: Event) throws -> [[String: Any]] {
        let flags = try XCTUnwrap(contextEntry(event.context?["flags"]))
        return try XCTUnwrap(flags["values"] as? [[String: Any]])
    }
    
    func testSerialize() throws {
        let scope = fixture.scope
        let actual = scope.serialize()
        
        // Changing the original doesn't modify the serialized
        scope.setTag(value: "another", key: "another")
        scope.setExtra(value: "another", key: "another")
        scope.setContext(value: ["": 1], key: "another")
        scope.setUser(User())
        scope.setDist("")
        scope.setEnvironment("")
        scope.setFingerprint([])
        scope.setLevel(SentryLevel.debug)
        scope.clearBreadcrumbs()
        scope.addAttachment(TestData.fileAttachment)
        scope.span = fixture.transaction
        
        XCTAssertEqual(["key": "value"], actual["tags"] as? [String: String])
        XCTAssertEqual(["key": "value"], actual["extra"] as? [String: String])
        
        XCTAssertEqual(fixture.context, actual["context"] as? [String: [String: String]])
        
        let propagationContext = fixture.scope.propagationContext
        XCTAssertEqual(["span_id": propagationContext.spanId.sentrySpanIdString, "trace_id": propagationContext.traceId.sentryIdString], actual["traceContext"] as? [String: String])
        
        let actualUser = actual["user"] as? [String: Any]
        XCTAssertEqual(fixture.ipAddress, actualUser?["ip_address"] as? String)
        
        XCTAssertEqual("dist", actual["dist"] as? String)
        XCTAssertEqual(fixture.environment, actual["environment"] as? String)
        XCTAssertEqual(fixture.fingerprint, actual["fingerprint"] as? [String])
        XCTAssertEqual("info", actual["level"] as? String)
        XCTAssertNil(actual["transaction"])
        XCTAssertNotNil(actual["breadcrumbs"])
    }

    func testInitWithScope() throws {
        let scope = fixture.scope
        scope.span = fixture.transaction

        let snapshot = try XCTUnwrap(scope.serialize() as? [String: AnyHashable])

        let cloned = Scope(scope: scope)
        XCTAssertEqual(try XCTUnwrap(cloned.serialize() as? [String: AnyHashable]), snapshot)
        XCTAssertEqual(scope.propagationContext.spanId, cloned.propagationContext.spanId)
        XCTAssertEqual(scope.propagationContext.traceId, cloned.propagationContext.traceId)
        XCTAssertEqual(scope.attributes as NSDictionary, cloned.attributes as NSDictionary)

        let (event1, event2) = (Event(), Event())
        (event1.timestamp, event2.timestamp) = (fixture.date, fixture.date)
        event2.eventId = event1.eventId
        scope.applyTo(event: event1, maxBreadcrumbs: 10)
        cloned.applyTo(event: event2, maxBreadcrumbs: 10)
        XCTAssertEqual(event1.serialize() as NSDictionary, event2.serialize() as NSDictionary)

        cloned.setExtras(["aa": "b"])
        cloned.setTags(["ab": "c"])
        cloned.addBreadcrumb(Breadcrumb(level: .debug, category: "http2"))
        cloned.setUser(User(userId: "aid"))
        cloned.setContext(value: ["ae": "af"], key: "myContext")
        cloned.setDist("a456")
        cloned.setEnvironment("a789")

        XCTAssertEqual(try XCTUnwrap(scope.serialize() as? [String: AnyHashable]), snapshot)
        XCTAssertNotEqual(try XCTUnwrap(scope.serialize() as? [String: AnyHashable]), try XCTUnwrap(cloned.serialize() as? [String: AnyHashable]))
    }

    func testInitWithScope_shouldCopyCurrentScreen() {
        // -- Arrange --
        let scope = Scope()
        scope.currentScreen = "HomeScreen"

        // -- Act --
        let cloned = Scope(scope: scope)
        cloned.currentScreen = "SettingsScreen"

        // -- Assert --
        XCTAssertEqual(Scope(scope: scope).currentScreen, "HomeScreen")
        XCTAssertEqual(scope.currentScreen, "HomeScreen")
        XCTAssertEqual(cloned.currentScreen, "SettingsScreen")
    }

    func testInitWithScope_whenBreadcrumbRingIsFull_shouldEvictOldestAndKeepNewBreadcrumb() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 3)
        for i in 0..<3 {
            let crumb = Breadcrumb()
            crumb.message = "crumb\(i)"
            scope.addBreadcrumb(crumb)
        }

        // -- Act --
        let cloned = Scope(scope: scope)
        let crumb = Breadcrumb()
        crumb.message = "crumb3"
        cloned.addBreadcrumb(crumb)

        // -- Assert --
        let serialized = cloned.serialize()["breadcrumbs"] as? [[String: Any]]
        XCTAssertEqual(serialized?.compactMap { $0["message"] as? String }, ["crumb1", "crumb2", "crumb3"])

        let event = Event()
        cloned.applyTo(event: event, maxBreadcrumbs: 10)
        XCTAssertEqual(event.breadcrumbs?.compactMap(\.message), ["crumb1", "crumb2", "crumb3"])
    }

    func testInitWithScope_whenSourceRingAlreadyWrapped_shouldKeepEvictingOldestOnClone() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 3)
        for i in 0..<5 {
            let crumb = Breadcrumb()
            crumb.message = "\(i)"
            scope.addBreadcrumb(crumb)
        }

        // -- Act --
        let cloned = Scope(scope: scope)

        // -- Assert --
        XCTAssertEqual(cloned.breadcrumbs().compactMap(\.message), ["2", "3", "4"])

        let fifth = Breadcrumb()
        fifth.message = "5"
        cloned.addBreadcrumb(fifth)
        XCTAssertEqual(cloned.breadcrumbs().compactMap(\.message), ["3", "4", "5"])

        let sixth = Breadcrumb()
        sixth.message = "6"
        cloned.addBreadcrumb(sixth)
        XCTAssertEqual(cloned.breadcrumbs().compactMap(\.message), ["4", "5", "6"])
        XCTAssertEqual(scope.breadcrumbs().compactMap(\.message), ["2", "3", "4"])
    }

    func testInitWithScope_whenMaxBreadcrumbsIsOne_shouldReplaceTheOnlyBreadcrumb() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 1)
        let first = Breadcrumb()
        first.message = "crumb0"
        scope.addBreadcrumb(first)

        // -- Act --
        let cloned = Scope(scope: scope)
        let second = Breadcrumb()
        second.message = "crumb1"
        cloned.addBreadcrumb(second)

        // -- Assert --
        XCTAssertEqual(cloned.breadcrumbs().compactMap(\.message), ["crumb1"])
    }

    func testInitWithScope_whenMaxBreadcrumbsIsZero_shouldKeepBreadcrumbsEmpty() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 0)

        // -- Act --
        let cloned = Scope(scope: scope)
        cloned.addBreadcrumb(fixture.breadcrumb)

        // -- Assert --
        XCTAssertNil(cloned.serialize()["breadcrumbs"])
    }

    func testInitWithScope_whenRingIsNotFull_shouldAppendWithoutOverwritingOldest() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        for i in 0..<2 {
            let crumb = Breadcrumb()
            crumb.message = "crumb\(i)"
            scope.addBreadcrumb(crumb)
        }

        // -- Act --
        let cloned = Scope(scope: scope)
        let crumb = Breadcrumb()
        crumb.message = "crumb2"
        cloned.addBreadcrumb(crumb)

        // -- Assert --
        XCTAssertEqual(cloned.breadcrumbs().compactMap(\.message), ["crumb0", "crumb1", "crumb2"])
    }

    func testInitWithScope_whenFeatureFlagsChanged_shouldNotShareFutureMutations() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "first", result: true)

        // -- Act --
        let cloned = Scope(scope: scope)
        cloned.addFeatureFlag(name: "second", result: false)

        // -- Assert --
        let originalValues = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(originalValues.count, 1)
        XCTAssertEqual(originalValues.element(at: 0)?["flag"] as? String, "first")

        let clonedValues = try serializeFeatureFlagValues(from: cloned)
        XCTAssertEqual(clonedValues.count, 2)
        XCTAssertEqual(clonedValues.element(at: 0)?["flag"] as? String, "first")
        XCTAssertEqual(clonedValues.element(at: 1)?["flag"] as? String, "second")
    }

    func testFeatureFlags_whenUpdatingExistingFlag_shouldRefreshAsNewest() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "first", result: false)
        scope.addFeatureFlag(name: "second", result: true)

        // -- Act --
        scope.addFeatureFlag(name: "first", result: true)

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "second")
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, true)
        XCTAssertEqual(values.element(at: 1)?["flag"] as? String, "first")
        XCTAssertEqual(values.element(at: 1)?["result"] as? Bool, true)
    }

    func testFeatureFlags_whenOverflow_shouldDropOldestFlag() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        for index in 0..<100 {
            scope.addFeatureFlag(name: "flag-\(index)", result: true)
        }

        // -- Act --
        scope.addFeatureFlag(name: "flag-100", result: false)

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 100)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "flag-1")
        XCTAssertEqual(values.element(at: 99)?["flag"] as? String, "flag-100")
    }

    func testFeatureFlags_whenMaxFeatureFlagsConfigured_shouldRetainMostRecentFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 3)

        // -- Act --
        for index in 0..<5 {
            scope.addFeatureFlag(name: "flag-\(index)", result: true)
        }

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "flag-2")
        XCTAssertEqual(values.element(at: 2)?["flag"] as? String, "flag-4")
    }

    func testFeatureFlags_whenMaxFeatureFlagsRaised_shouldRetainMoreThanTheDefault() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 2_000)

        // -- Act --
        for index in 0..<150 {
            scope.addFeatureFlag(name: "flag-\(index)", result: true)
        }

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 150)
    }

    func testFeatureFlags_whenMaxFeatureFlagsIsZero_shouldNotRecordFlagsContext() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 0)
        let observer = fixture.observer
        scope.add(observer)
        scope.span = fixture.transaction

        // -- Act --
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: false)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 1, "An unseeded observer needs only the first empty context")
        XCTAssertNil(observer.context?["flags"])
        XCTAssertNil(serializeFeatureFlags(from: scope))
        let span = try XCTUnwrap(fixture.transaction as? SentrySpanInternal)
        let data = try XCTUnwrap(span.serialize()["data"] as? [String: Any])
        XCTAssertEqual(data["flag.evaluation.checkout"] as? Bool, false)
    }

    func testAddFeatureFlag_whenDisabledWithManualFlagsContext_shouldPublishRemovalOnce() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 0)
        scope.setContext(value: ["custom": true], key: "flags")
        let observer = fixture.observer
        scope.add(observer)

        // -- Act --
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 1)
        XCTAssertNil(observer.context?["flags"])
        XCTAssertNil(serializeFeatureFlags(from: scope))
    }

    func testAddFeatureFlag_whenDisabledAndObserverMissedRemoval_shouldPublishRemovalOnce() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 0)
        let observer = fixture.observer
        scope.setContext(value: ["custom": true], key: "flags")
        observer.setContext(scope.context())
        scope.removeContext(key: "flags")
        // Cache the empty context before registering the observer that missed the removal.
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.add(observer)

        // -- Act --
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertNil(observer.context?["flags"])
        XCTAssertEqual(observer.setContextInvocations, 2)
    }

    func testAddFeatureFlag_whenDisabledAndPublishedFlagsAreRemovedDirectly_shouldPublishRemovalOnce() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 0)
        let observer = fixture.observer
        scope.add(observer)
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.contextDictionary["flags"] = ["custom": true]
        scope.setContext(value: ["name": "test"], key: "app")
        XCTAssertEqual(observer.context?["flags"]?["custom"] as? Bool, true)
        scope.contextDictionary.removeObject(forKey: "flags")

        // -- Act --
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertNil(observer.context?["flags"])
        XCTAssertEqual(observer.setContextInvocations, 3)
    }

    func testInitWithScope_whenMaxFeatureFlagsConfigured_shouldPreserveLimitInCopy() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 2)
        scope.addFeatureFlag(name: "first", result: true)
        scope.addFeatureFlag(name: "second", result: true)

        // -- Act --
        let cloned = Scope(scope: scope)
        cloned.addFeatureFlag(name: "third", result: true)

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: cloned)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "second")
        XCTAssertEqual(values.element(at: 1)?["flag"] as? String, "third")
    }

    func testApplyToEvent_whenScopeHasFeatureFlags_shouldApplyToRegularEvent() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "checkout", result: true)
        let event = Event()

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        let values = try featureFlagValues(from: actual)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "checkout")
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, true)
    }

    func testApplyToEvent_whenEventHasFeatureFlags_shouldKeepEventFlagsAndIgnoreScopeFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "shared", result: false)
        scope.addFeatureFlag(name: "scope-only", result: true)
        let event = Event()
        event.context = ["flags": ["values": [
            ["flag": "shared", "result": true],
            ["flag": "event-only", "result": false]
        ]]]

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        let values = try featureFlagValues(from: actual)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "shared")
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, true)
        XCTAssertEqual(values.element(at: 1)?["flag"] as? String, "event-only")
        XCTAssertEqual(values.element(at: 1)?["result"] as? Bool, false)
        XCTAssertFalse(values.contains { $0["flag"] as? String == "scope-only" })
    }

    func testApplyToEvent_whenFatalEvent_shouldNotApplyFeatureFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "checkout", result: true)
        let event = Event()
        event.isFatalEvent = true

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        XCTAssertNil(actual.context?["flags"])
    }

    func testApplyToEvent_whenTransaction_shouldNotApplyScopeFeatureFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "checkout", result: true)
        let event = Event()
        event.type = SentryEnvelopeItemTypes.transaction

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        XCTAssertNil(actual.context?["flags"])
    }

    func testApplyToEvent_whenReplay_shouldNotApplyScopeFeatureFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "checkout", result: true)
        let event = Event()
        event.type = SentryEnvelopeItemTypes.replayVideo

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        XCTAssertNil(actual.context?["flags"])
    }

    func testApplyToEvent_whenFeedback_shouldNotApplyScopeFeatureFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "checkout", result: true)
        let event = Event()
        event.type = SentryEnvelopeItemTypes.feedback

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        XCTAssertNil(actual.context?["flags"])
    }

    func testApplyToEvent_whenNonRegularEventHasFeatureFlags_shouldKeepEventFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        scope.addFeatureFlag(name: "scope", result: false)
        let event = Event()
        event.type = SentryEnvelopeItemTypes.transaction
        event.context = ["flags": ["values": [["flag": "event", "result": true]]]]

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        let values = try featureFlagValues(from: actual)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "event")
    }

    func testFeatureFlags_whenSettingActiveSpanAfterExistingFlags_shouldNotBackfillSpanData() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        let transaction = fixture.transaction
        scope.addFeatureFlag(name: "old", result: true)

        // -- Act --
        scope.span = transaction
        scope.addFeatureFlag(name: "new", result: true)

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "old")
        XCTAssertEqual(values.element(at: 1)?["flag"] as? String, "new")

        let data = try XCTUnwrap((try XCTUnwrap(transaction as? SentrySpanInternal)).serialize()["data"] as? [String: Any])
        XCTAssertNil(data["flag.evaluation.old"])
        XCTAssertEqual(try XCTUnwrap(data["flag.evaluation.new"] as? Bool), true)
    }

    func testFeatureFlags_whenActiveSpanAlreadyFinished_shouldUpdateScopeOnly() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        let transaction = fixture.transaction
        scope.span = transaction
        transaction.finish()

        // -- Act --
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "checkout")

        let data = try XCTUnwrap((try XCTUnwrap(transaction as? SentrySpanInternal)).serialize()["data"] as? [String: Any])
        XCTAssertNil(data["flag.evaluation.checkout"])
    }

    func testFeatureFlags_whenChildSpanIsActive_shouldNotInheritRootOrScopeFlags() throws {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        let transaction = fixture.transaction
        scope.span = transaction
        scope.addFeatureFlag(name: "root", result: true)
        let child = transaction.startChild(operation: "child")

        // -- Act --
        scope.span = child
        scope.addFeatureFlag(name: "child", result: true)

        // -- Assert --
        let values = try serializeFeatureFlagValues(from: scope)
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "root")
        XCTAssertEqual(values.element(at: 1)?["flag"] as? String, "child")

        let transactionData = try XCTUnwrap((try XCTUnwrap(transaction as? SentrySpanInternal)).serialize()["data"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(transactionData["flag.evaluation.root"] as? Bool), true)
        XCTAssertNil(transactionData["flag.evaluation.child"])

        let childData = try XCTUnwrap((try XCTUnwrap(child as? SentrySpanInternal)).serialize()["data"] as? [String: Any])
        XCTAssertNil(childData["flag.evaluation.root"])
        XCTAssertEqual(try XCTUnwrap(childData["flag.evaluation.child"] as? Bool), true)
    }

    func testApplyToEvent() {
        let actual = fixture.scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        let actualContext = actual?.context as? [String: [String: String]]

        XCTAssertEqual(fixture.tags, actual?.tags)
        XCTAssertEqual(fixture.extra, actual?.extra as? [String: String])
        XCTAssertEqual(fixture.user, actual?.user)
        XCTAssertEqual(fixture.dist, actual?.dist)
        XCTAssertEqual(fixture.environment, actual?.environment)
        XCTAssertEqual(fixture.fingerprint, actual?.fingerprint)
        XCTAssertEqual(fixture.level, actual?.level)
        XCTAssertEqual([fixture.breadcrumb], actual?.breadcrumbs)
        XCTAssertEqual(fixture.context["c"], actualContext?["c"])
        XCTAssertNotNil(actualContext?["trace"])
    }

    func testApplyToEvent_whenMaxBreadcrumbsIsUIntMax_shouldKeepBreadcrumbs() {
        let scope = Scope()
        scope.addBreadcrumb(Breadcrumb(level: .info, category: "test"))
        let event = Event()

        let actual = scope.applyTo(event: event, maxBreadcrumbs: .max)

        XCTAssertEqual(actual?.breadcrumbs?.count, 1)
    }

    func testOverlay_whenMaxBreadcrumbIsUIntMax_shouldKeepBreadcrumbs() {
        let scope = Scope()
        scope.addBreadcrumb(Breadcrumb(level: .info, category: "test"))
        let event = Event()

        scope.overlay(on: event, maxBreadcrumb: .max)

        XCTAssertEqual(event.breadcrumbs?.count, 1)
    }

    func testApplyAndOverlay_whenLevelChangesConcurrently_shouldNotStoreNone() {
        let scope = Scope()
        let done = SentryMutex(false)
        let flipper = Thread {
            while done.withLock({ !$0 }) {
                scope.setLevel(.error)
                scope.setLevel(.none)
            }
        }
        flipper.start()

        var applyNoneCount = 0
        var overlayNoneCount = 0
        for _ in 0..<20_000 {
            let applied = Event()
            applied.level = .fatal
            _ = scope.applyTo(event: applied, maxBreadcrumbs: 0)
            if applied.level == .none {
                applyNoneCount += 1
            }

            let overlaid = Event()
            overlaid.level = .fatal
            scope.overlay(on: overlaid, maxBreadcrumb: 0)
            if overlaid.level == .none {
                overlayNoneCount += 1
            }
        }

        done.withLock { $0 = true }
        while !flipper.isFinished {
            Thread.sleep(forTimeInterval: 0.001)
        }

        XCTAssertEqual(applyNoneCount, 0)
        XCTAssertEqual(overlayNoneCount, 0)
    }

    func testApplyToEvent_EventWithTags() {
        let tags = NSMutableDictionary(dictionary: ["my": "tag"])
        let event = fixture.event
        event.tags = tags as? [String: String]
        
        let actual = fixture.scope.applyTo(event: event, maxBreadcrumbs: 10)
        
        tags.addEntries(from: fixture.tags)
        XCTAssertEqual(tags as? [String: String], actual?.tags)
    }
    
    func testApplyToEvent_EventWithExtra() {
        let extra = NSMutableDictionary(dictionary: ["my": "extra"])
        let event = fixture.event
        event.extra = extra as? [String: String]
        
        let actual = fixture.scope.applyTo(event: event, maxBreadcrumbs: 10)
        
        extra.addEntries(from: fixture.extra)
        XCTAssertEqual(extra as? [String: String], actual?.extra as? [String: String])
    }
    
    func testApplyToEvent_ScopeWithoutUser() {
        let scope = fixture.scope
        scope.setUser(nil)
        
        let event = fixture.event
        event.user = fixture.user
        
        let actual = scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        
        XCTAssertEqual(fixture.user, actual?.user)
    }
    
    func testIsEqual_whenOnlyReceiverHasUser_shouldReturnFalse() {
        // -- Arrange --
        let scopeWithUser = Scope()
        scopeWithUser.setUser(User(userId: "id"))
        let scopeWithoutUser = Scope()

        // -- Act --
        let result = scopeWithUser.isEqual(scopeWithoutUser)

        // -- Assert --
        XCTAssertFalse(result)
    }

    func testApplyToEvent_ScopeWithoutDist() {
        let scope = fixture.scope
        scope.setDist(nil)
        
        let event = fixture.event
        event.dist = "myDist"
        
        let actual = scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        
        XCTAssertEqual(event.dist, actual?.dist)
    }
    
    func testApplyToEvent_ScopeWithSpan() throws {
        let scope = fixture.scope
        scope.span = fixture.transaction
        
        let actual = scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        let trace = try XCTUnwrap(contextEntry(fixture.event.context?["trace"]))

        XCTAssertEqual(actual?.transaction, fixture.transactionName)
        XCTAssertEqual(trace["op"] as? String, fixture.transactionOperation)
        XCTAssertEqual(trace["trace_id"] as? String, fixture.transaction.traceId.sentryIdString)
        XCTAssertEqual(trace["span_id"] as? String, fixture.transaction.spanId.sentrySpanIdString)
        XCTAssertEqual(trace["status"] as? String, "ok")
    }
    
    func testApplyToEvent_EventWithDist() {
        let event = fixture.event
        event.dist = "myDist"
        
        let actual = fixture.scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        
        XCTAssertEqual(event.dist, actual?.dist)
    }
    
    func testApplyToEvent_ScopeWithoutEnvironment() {
        let scope = fixture.scope
        scope.setEnvironment(nil)
        
        let event = fixture.event
        event.environment = "myEnvironment"
        
        let actual = scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        
        XCTAssertEqual(event.environment, actual?.environment)
    }
    
    func testApplyToEvent_EventWithEnvironment() {
        let event = fixture.event
        event.environment = "myEnvironment"
        
        let actual = fixture.scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)
        
        XCTAssertEqual(event.environment, actual?.environment)
    }

    func testApplyToEvent_ForFatalEvent_DoesNotApplyScope() {
        let event = fixture.event
        event.isFatalEvent = true

        let actual = fixture.scope.applyTo(event: fixture.event, maxBreadcrumbs: 10)

        XCTAssertNil(actual?.tags)
        XCTAssertNil(actual?.extra)
    }
    
    func testSpan_FromMultipleThreads() {
        let scope = fixture.scope
        
        testConcurrentModifications(asyncWorkItems: 20, writeLoopCount: 10, writeWork: { _ in
            
            scope.span = sentrySpan(from: SentryTracer(transactionContext: TransactionContext(name: self.fixture.transactionName, operation: self.fixture.transactionOperation), hub: nil))
            
        }, readWork: {
            XCTAssertNotNil(scope.span)
        })
    }
    
    func testMaxBreadcrumbs_IsZero() {
        let scope = Scope(maxBreadcrumbs: 0)
        
        scope.addBreadcrumb(fixture.breadcrumb)
        
        let serialized = scope.serialize()
        XCTAssertNil(serialized["breadcrumbs"])
    }
    
    func testMaxBreadcrumbs_IsNegative() {
        let scope = Scope(maxBreadcrumbs: Int.min)
        
        scope.addBreadcrumb(fixture.breadcrumb)
        
        let serialized = scope.serialize()
        XCTAssertNil(serialized["breadcrumbs"])
    }
    
    func testApplyToEvent_EventWithContext() {
        let context = NSMutableDictionary(dictionary: ["my": ["extra": "context"],
                                                       "trace": fixture.scope.propagationContext.traceContextForEvent() ])
        let event = fixture.event
        event.storeContext(context as? [String: Any])
        
        let actual = fixture.scope.applyTo(event: event, maxBreadcrumbs: 10)
        
        context.addEntries(from: fixture.context)
        XCTAssertEqual(context as? [String: [String: String]],
                       actual?.context as? [String: [String: String]])
    }

    func testApplyToEvent_nonDictionaryContextValue_keepsOtherContext() {
        let scope = Scope()
        scope.contextDictionary["os"] = ["name": "iOS"]
        scope.contextDictionary["legacy"] = "scalar"
        let event = Event()
        event.context = ["app": ["app_id": "abc"], "os": ["version": "17"]]

        let actual = scope.applyTo(event: event, maxBreadcrumbs: 10)

        XCTAssertEqual(contextEntry(actual?.context?["os"])?["name"] as? String, "iOS")
        XCTAssertEqual(contextEntry(actual?.context?["os"])?["version"] as? String, "17")
        XCTAssertEqual(contextEntry(actual?.context?["app"])?["app_id"] as? String, "abc")
        XCTAssertNil(actual?.context?["legacy"])
    }

    func testApplyToEvent_whenTransactionTracerIsUnbound_shouldPopulateTransactionTrace() throws {
        // -- Arrange --
        let scope = Scope()
        let tracer = SentryTracer(transactionContext: TransactionContext(name: "Tap", operation: "ui.action.click"), hub: nil)
        tracer.finish(status: .cancelled)
        let transaction = Transaction(trace: tracer, children: [])
        transaction.context = ["custom": ["key": "value"]]
        scope.span = sentrySpan(from: tracer)
        scope.span = nil

        // -- Act --
        let actual = scope.applyTo(event: transaction, maxBreadcrumbs: 10)

        // -- Assert --
        let trace = try XCTUnwrap(contextEntry(actual?.context?["trace"]))
        XCTAssertEqual(trace["op"] as? String, "ui.action.click")
        XCTAssertEqual(trace["trace_id"] as? String, tracer.traceId.sentryIdString)
        XCTAssertEqual(trace["span_id"] as? String, tracer.spanId.sentrySpanIdString)
        XCTAssertEqual(trace["status"] as? String, "cancelled")
        XCTAssertEqual((contextEntry(actual?.context?["custom"]))?["key"] as? String, "value")
    }

    func testApplyToEvent_whenAnotherSpanIsBound_shouldUseTransactionTrace() throws {
        // -- Arrange --
        let scope = Scope()
        let tracer = SentryTracer(transactionContext: TransactionContext(name: "Tap", operation: "ui.action.click"), hub: nil)
        let transaction = Transaction(trace: tracer, children: [])
        scope.span = sentrySpan(from: SentryTracer(transactionContext: TransactionContext(name: "Other", operation: "other.operation"), hub: nil))

        // -- Act --
        let actual = scope.applyTo(event: transaction, maxBreadcrumbs: 10)

        // -- Assert --
        let trace = try XCTUnwrap(contextEntry(actual?.context?["trace"]))
        XCTAssertEqual(trace["op"] as? String, "ui.action.click")
        XCTAssertEqual(trace["trace_id"] as? String, tracer.traceId.sentryIdString)
        XCTAssertEqual(trace["span_id"] as? String, tracer.spanId.sentrySpanIdString)
    }

    func testApplyToEvent_EventWithError_contextHasTrace() {
        let event = fixture.event
        event.exceptions = [Exception(value: "Error", type: "Exception")]

        let actual = fixture.scope.applyTo(event: event, maxBreadcrumbs: 10)

        XCTAssertNotNil(actual?.context?["trace"])
    }
    
    func testApplyToEvent_whenContextValuesHaveMixedTypes_shouldMergeDictionariesAndReplaceOthers() throws {
        // -- Arrange --
        let scope = Scope()
        scope.setContext(value: [
            "nested": ["scope": "kept", "shared": "scope"],
            "number": 1,
            "list": ["scope"],
            "replacedByDictionary": "scope"
        ], key: "mixed")
        let event = Event()
        event.storeContext([
            "mixed": [
                "nested": ["event": "added", "shared": "event"],
                "number": 2,
                "list": ["event"],
                "date": Date(timeIntervalSince1970: 0),
                "replacedByDictionary": ["event": true]
            ] as [String: Any]
        ])

        // -- Act --
        let actual = try XCTUnwrap(scope.applyTo(event: event, maxBreadcrumbs: 10))

        // -- Assert --
        let mixed = try XCTUnwrap(actual.context?["mixed"] as? [String: Any])
        XCTAssertEqual(mixed["nested"] as? [String: String], ["scope": "kept", "event": "added", "shared": "event"])
        XCTAssertEqual(mixed["number"] as? Int, 2)
        XCTAssertEqual(mixed["list"] as? [String], ["event"])
        XCTAssertEqual(mixed["date"] as? Date, Date(timeIntervalSince1970: 0))
        XCTAssertEqual(mixed["replacedByDictionary"] as? [String: Bool], ["event": true])
    }

    func testApplyToEvent_EventWithContext_MergesContext() {
        let context = NSMutableDictionary(dictionary: [
            "first": ["a": "b", "c": "d"], "trace": fixture.scope.propagationContext.traceContextForEvent()])
        let event = fixture.event
        event.storeContext(context as? [String: Any])
        
        let expectedAppContext = [
            "first": [ "a": "b", "c": "d", "e": "f"],
            "second": ["0": "1" ]
        ]
        
        // The existing values from the scope get overwritten by the values of the event
        // "a": [12:1] will be overwritten with "a": "b"
        // "c": "c" will be overwritten with "c": "d"
        // "e": "f" gets added from the scope to the event
        let scope = fixture.scope
        scope.setContext(value: ["a": [12: 1], "c": "c", "e": "f"], key: "first")
        scope.setContext(value: ["0": "1"], key: "second")
        
        let actual = scope.applyTo(event: event, maxBreadcrumbs: 10)
        let actualContext = actual?.context as? [String: [String: String]]
        
        context.addEntries(from: fixture.context)
        context.addEntries(from: expectedAppContext)
        
        XCTAssertEqual(context as? [String: [String: String]],
                       actualContext)
    }
        
    func testClear() {
        let scope = fixture.scope
        scope.clear()
        
        let expected = Scope(maxBreadcrumbs: fixture.maxBreadcrumbs)
        XCTAssertEqual(expected, scope)
        XCTAssertEqual(0, scope.attachments.count)
        XCTAssertEqual(0, scope.attributes.count)
    }

    func testClear_whenScopeHasFeatureFlags_shouldClearFeatureFlags() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: fixture.maxBreadcrumbs)
        scope.addFeatureFlag(name: "first", result: true)

        // -- Act --
        scope.clear()

        // -- Assert --
        XCTAssertNil(serializeFeatureFlags(from: scope))
    }

    func testClearFeatureFlags_whenScopeHasFeatureFlags_shouldClearFeatureFlags() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: fixture.maxBreadcrumbs)
        scope.addFeatureFlag(name: "first", result: true)

        // -- Act --
        scope.clearFeatureFlags()

        // -- Assert --
        XCTAssertNil(serializeFeatureFlags(from: scope))
    }
    
    func testAttachmentsIsACopy() {
        let scope = fixture.scope
        
        let attachments = scope.attachments
        scope.addAttachment(TestData.fileAttachment)
        
        XCTAssertEqual(1, attachments.count)
    }
    
    func testClearAttachments() {
        let scope = fixture.scope
        scope.addAttachment(TestData.fileAttachment)
        
        scope.clearAttachments()
        
        XCTAssertEqual(0, scope.attachments.count)
    }

    func testInitWithScope_whenCrashReportAttachmentsExist_shouldCopyThemSeparately() throws {
        // -- Arrange --
        let scope = Scope()
        scope.addAttachment(TestData.fileAttachment)
        scope.addCrashReportAttachment(inPath: "/tmp/crash-screenshot.png")

        // -- Act --
        let cloned = Scope(scope: scope)

        // -- Assert --
        XCTAssertEqual(cloned.attachments.count, 1)
        XCTAssertEqual(cloned.attachments.first?.filename, TestData.fileAttachment.filename)
        XCTAssertEqual(cloned.crashReportAttachments.count, 1)
        XCTAssertEqual(cloned.crashReportAttachments.first?.path, "/tmp/crash-screenshot.png")
    }

    func testClearAttachments_whenCrashReportAttachmentsExist_shouldKeepThem() {
        // -- Arrange --
        let scope = Scope()
        scope.addAttachment(TestData.fileAttachment)
        scope.addCrashReportAttachment(inPath: "/tmp/crash-screenshot.png")

        // -- Act --
        scope.clearAttachments()

        // -- Assert --
        XCTAssertEqual(scope.attachments.count, 0)
        XCTAssertEqual(scope.crashReportAttachments.count, 1)
    }
    
    // With this test we test if modifications from multiple threads don't lead to a crash.
    func testModifyingFromMultipleThreads() {
        let scope = fixture.scope
        
        // The number is kept small for the CI to not take too long.
        // If you really want to test this increase to 100_000 or so.
        testConcurrentModifications(asyncWorkItems: 2, writeLoopCount: 10, writeWork: { _ in
            
            let key = "key"
            
            _ = Scope(scope: scope)
            
            for _ in 0...100 {
                scope.addBreadcrumb(self.fixture.breadcrumb)
            }
            
            scope.serialize()
            scope.clearBreadcrumbs()
            scope.addBreadcrumb(self.fixture.breadcrumb)
            
            scope.applyTo(session: SentrySession(releaseName: "1.0.0", distinctId: "some-id"))
            
            scope.setFingerprint(nil)
            scope.setFingerprint(["finger", "print"])
            
            scope.setContext(value: ["some": "value"], key: key)
            scope.removeContext(key: key)

            scope.addFeatureFlag(name: key, result: true)
            
            scope.setExtra(value: 1, key: key)
            scope.removeExtra(key: key)
            scope.setExtras(["value": "1", "value2": "2"])
            
            scope.applyTo(event: TestData.event, maxBreadcrumbs: 5)
            
            scope.setTag(value: "value", key: key)
            scope.removeTag(key: key)
            scope.setTags(["tag1": "hello", "tag2": "hello"])
            
            scope.addAttachment(TestData.fileAttachment)
            scope.clearAttachments()
            scope.addAttachment(TestData.fileAttachment)
            
            scope.span = sentrySpan(from: SentryTracer(transactionContext: TransactionContext(name: self.fixture.transactionName, operation: self.fixture.transactionOperation), hub: nil))
            
            for _ in 0...10 {
                scope.addBreadcrumb(self.fixture.breadcrumb)
            }
            scope.serialize()
            
            scope.setUser(self.fixture.user)
            scope.setDist("dist")
            scope.setEnvironment("env")
            scope.setLevel(SentryLevel.debug)
            
            scope.applyTo(session: SentrySession(releaseName: "1.0.0", distinctId: "some-id"))
            scope.applyTo(event: TestData.event, maxBreadcrumbs: 5)
            
            scope.serialize()
        })
    }

    func testModifyingFromMultipleThreads_withObserverAsyncDispatch() {
        // Regression test for https://github.com/getsentry/sentry-react-native/issues/5995
        // Before the fix, the scope passed mutable collections directly to observers.
        // Observers like SentryWatchdogTerminationScopeObserver dispatch async work that
        // iterates the collection after the @synchronized lock is released, causing a
        // concurrent read+write race (EXC_BAD_ACCESS).
        let scope = Scope(maxBreadcrumbs: 10)
        let observer = AsyncIteratingObserver()
        scope.add(observer)

        testConcurrentModifications(asyncWorkItems: 3, writeLoopCount: 100, writeWork: { i in
            let key = "key-\(i % 5)"

            scope.setContext(value: ["k": "v-\(i)"], key: key)
            scope.removeContext(key: "key-\(i % 3)")

            scope.setTag(value: "v-\(i)", key: key)
            scope.removeTag(key: "key-\(i % 3)")
            scope.setTags(["a": "1", "b": "2"])

            scope.setExtra(value: i, key: key)
            scope.removeExtra(key: "key-\(i % 3)")
            scope.setExtras(["x": 1, "y": 2])

            scope.setFingerprint(["fp-\(i)"])
        })

        // If the test completes without a crash or TSan error, the fix works.
    }

    func testAddObserverWhileEnumeratingObservers() {
        // Regression test for https://github.com/getsentry/sentry-react-native/issues/6131
        // addScopeObserver: mutates the observers array, which can race with
        // observer enumeration in setter methods, causing EXC_BREAKPOINT.
        let scope = Scope(maxBreadcrumbs: 10)

        testConcurrentModifications(asyncWorkItems: 5, writeLoopCount: 200, writeWork: { i in
            scope.setTag(value: "v-\(i)", key: "key-\(i % 5)")
            scope.setExtra(value: i, key: "key-\(i % 5)")
            scope.setContext(value: ["k": "v-\(i)"], key: "ctx-\(i % 5)")
            scope.setUser(User(userId: "user-\(i)"))
            scope.setDist("dist-\(i)")
            scope.setEnvironment("env-\(i)")
            scope.addBreadcrumb(self.fixture.breadcrumb)

            if i % 10 == 0 {
                scope.add(AsyncIteratingObserver())
            }
        })
    }

    // swiftlint:disable no_breadcrumb_data_setter
    func testAddBreadcrumb_storesDefensiveCopy() {
        let scope = Scope(maxBreadcrumbs: 5)
        let crumb = Breadcrumb(level: .info, category: "ui")
        crumb.message = "before"
        (["key": "before"] as [String: Any]).forEach { crumb.setData(value: $0.value, key: $0.key) }

        scope.addBreadcrumb(crumb)

        crumb.message = "after"
        (["key": "after"] as [String: Any]).forEach { crumb.setData(value: $0.value, key: $0.key) }

        let stored = scope.breadcrumbs().first
        XCTAssertNotNil(stored)
        XCTAssertFalse(stored === crumb,
            "Scope should store a copy, not the original object")
        XCTAssertEqual(stored?.message, "before",
            "Stored breadcrumb should not reflect mutations to the original")
        XCTAssertEqual(stored?.data?["key"] as? String, "before",
            "Stored breadcrumb data should not reflect mutations to the original")
    }
    // swiftlint:enable no_breadcrumb_data_setter

    // swiftlint:disable no_breadcrumb_data_setter
    func testAddBreadcrumb_evictionDoesNotCrash_whenReadConcurrently() {
        // Regression test for https://github.com/getsentry/sentry-cocoa/issues/8013
        // The ring buffer evicts old breadcrumbs when full. Without a defensive copy,
        // the evicted breadcrumb's dealloc can race with a concurrent reader calling
        // serialize on the same object, causing EXC_BAD_ACCESS.
        let maxCrumbs = 5
        let scope = Scope(maxBreadcrumbs: maxCrumbs)

        let queue = DispatchQueue(label: "test.breadcrumb.race", attributes: .concurrent)
        let expectation = expectation(description: "concurrent breadcrumb race")
        expectation.expectedFulfillmentCount = 3

        // Writer: continuously add breadcrumbs, forcing evictions
        queue.async {
            for i in 0..<2_000 {
                let crumb = Breadcrumb(level: .info, category: "cat-\(i)")
                crumb.message = "message-\(i)"
                (["iteration": i, "padding": String(repeating: "x", count: 100)] as [String: Any]).forEach { crumb.setData(value: $0.value, key: $0.key) }
                scope.addBreadcrumb(crumb)
            }
            expectation.fulfill()
        }

        // Reader 1: continuously read and serialize breadcrumbs
        queue.async {
            for _ in 0..<2_000 {
                let crumbs = scope.breadcrumbs()
                for crumb in crumbs {
                    _ = crumb.serialize()
                }
            }
            expectation.fulfill()
        }

        // Reader 2: continuously apply scope to events
        queue.async {
            for _ in 0..<1_000 {
                let event = Event()
                scope.applyTo(event: event, maxBreadcrumbs: UInt(maxCrumbs))
            }
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 30)
    }
    // swiftlint:enable no_breadcrumb_data_setter

    func testScopeObserver_passesDistinctCopyToObservers() {
        // Verify that observers receive a different object (copy) than the internal
        // mutable collection, preventing race conditions when observers dispatch async work.
        let sut = Scope()
        let observer = IdentityCapturingObserver()
        sut.add(observer)

        sut.setContext(value: ["k": "v"], key: "key")
        XCTAssertNotNil(observer.lastContext)
        XCTAssertFalse(observer.lastContext === sut.contextDictionary,
            "Observer should receive a copy, not the internal mutable contextDictionary")

        sut.setTag(value: "v", key: "key")
        XCTAssertNotNil(observer.lastTags)
        XCTAssertFalse(observer.lastTags === sut.tagDictionary,
            "Observer should receive a copy, not the internal mutable tagDictionary")

        sut.setExtra(value: 1, key: "key")
        XCTAssertNotNil(observer.lastExtras)
        XCTAssertFalse(observer.lastExtras === sut.extraDictionary,
            "Observer should receive a copy, not the internal mutable extraDictionary")

        sut.setFingerprint(["fp"])
        XCTAssertNotNil(observer.lastFingerprint)
        XCTAssertFalse(observer.lastFingerprint === sut.fingerprintArray,
            "Observer should receive a copy, not the internal mutable fingerprintArray")
    }

    func testScopeObserver_setUser() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let user = TestData.user
        sut.setUser(user)
        
        XCTAssertEqual(user, observer.user)
    }
    
    func testScopeObserver_setTags() {
        let sut = Scope()
        
        sut.setTags(fixture.tags)
        
        XCTAssertEqual(fixture.tags, sut.tags)
    }
    
    func testScopeObserver_setTagValue() {
        let sut = Scope()
        
        sut.setTag(value: "tag", key: "tag")
        
        XCTAssertEqual( ["tag": "tag"], sut.tags)
    }
    
    func testScopeObserver_removeTag() {
        let sut = Scope()
        
        sut.setTag(value: "tag", key: "tag")
        sut.removeTag(key: "tag")
        
        XCTAssertEqual(0, sut.tags.count)
    }
    
    func testScopeObserver_setExtras() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        sut.setExtras( fixture.extra)
        
        XCTAssertEqual(fixture.extra, observer.extras as? [String: String])
    }
    
    func testScopeObserver_setExtraValue() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let extras = ["extra": 1]
        
        sut.setExtra(value: 1, key: "extra")
        XCTAssertEqual(extras, observer.extras as? [String: Int])
    }
    
    func testScopeObserver_removeExtra() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        sut.setExtras(["extra": 1])
        sut.removeExtra(key: "extra")
        
        XCTAssertEqual(0, observer.extras?.count)
    }
    
    func testScopeObserver_setContext() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let value = ["extra": 1]
        sut.setContext(value: ["extra": 1], key: "context")
        
        XCTAssertEqual(["context": value], observer.context as? [String: [String: Int]])
    }

    func testScopeObserver_addFeatureFlag_shouldSetFlagsContext() throws {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)

        sut.addFeatureFlag(name: "checkout", result: true)

        let flags = try XCTUnwrap(contextEntry(observer.context?["flags"]))
        let values = try XCTUnwrap(flags["values"] as? [[String: Any]])
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "checkout")
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, true)
    }

    func testAddFeatureFlag_whenUnchanged_shouldOnlyUpdateActiveSpan() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.span = fixture.transaction

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 1)
        let span = try XCTUnwrap(fixture.transaction as? SentrySpanInternal)
        let data = try XCTUnwrap(span.serialize()["data"] as? [String: Any])
        XCTAssertEqual(data["flag.evaluation.checkout"] as? Bool, true)
    }

    func testAddFeatureFlag_whenUnrelatedContextChanges_shouldNotRepeatUpdate() {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.setContext(value: ["name": "test"], key: "app")

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 2)
        XCTAssertNotNil(observer.context?["flags"])
    }

    func testAddFeatureFlag_whenValueChanges_shouldNotifyObservers() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: false)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 2)
        let flags = try XCTUnwrap(observer.context?["flags"])
        let values = try XCTUnwrap(flags["values"] as? [[String: Any]])
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, false)
    }

    func testAddFeatureFlag_whenObserverReenters_shouldRestoreLatestCrashContext() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.add(SentryKSCrash.Scope.Observer(maxBreadcrumbs: 5))
        defer { sentrycrash_scopesync_reset() }
        sut.addFeatureFlag(name: "first", result: true)
        sut.addFeatureFlag(name: "second", result: true)
        observer.onNextContext = { [weak sut] in
            sut?.addFeatureFlag(name: "first", result: false)
        }
        // The crash observer receives the nested update before the outer one.
        sut.addFeatureFlag(name: "first", result: true)

        // -- Act --
        sut.addFeatureFlag(name: "first", result: false)
        sut.addFeatureFlag(name: "first", result: false)

        // -- Assert --
        let values = try crashFeatureFlagValues()
        XCTAssertEqual(values.compactMap { $0["flag"] as? String }, ["second", "first"])
        XCTAssertEqual(values.last?["result"] as? Bool, false)
        XCTAssertEqual(observer.setContextInvocations, 5)
    }

    func testAddFeatureFlag_whenReevaluatedDuringOuterNotification_shouldRestoreCrashContext() throws {
        // -- Arrange --
        let sut = Scope()
        let first = fixture.observer
        let last = fixture.observer
        sut.add(first)
        sut.add(SentryKSCrash.Scope.Observer(maxBreadcrumbs: 5))
        defer { sentrycrash_scopesync_reset() }
        sut.add(last)
        first.onNextContext = { [weak sut, weak last] in
            sut?.addFeatureFlag(name: "checkout", result: false)
            // The outer notification will overwrite the crash snapshot before reaching last.
            last?.onNextContext = { [weak sut] in
                sut?.addFeatureFlag(name: "checkout", result: false)
            }
        }

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(try serializeFeatureFlagValues(from: sut).first?["result"] as? Bool, false)
        XCTAssertEqual(try crashFeatureFlagValues().first?["result"] as? Bool, false)
    }

    func testAddFeatureFlag_whenBufferWasUpdatedDirectly_shouldPublishLatestFlags() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "first", result: true)
        sut.featureFlagBuffer.add(name: "second", result: true)

        // -- Act --
        sut.addFeatureFlag(name: "second", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 2)
        let values = try XCTUnwrap(observer.context?["flags"]?["values"] as? [[String: Any]])
        XCTAssertEqual(values.compactMap { $0["flag"] as? String }, ["first", "second"])
    }

    func testAddFeatureFlag_whenFlagsContextReplaced_shouldRestoreFlags() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.setContext(value: ["custom": "value"], key: "flags")

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 3)
        let flags = try XCTUnwrap(observer.context?["flags"])
        let values = try XCTUnwrap(flags["values"] as? [[String: Any]])
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "checkout")
        XCTAssertEqual(try serializeFeatureFlagValues(from: sut).count, 1)
    }

    func testAddFeatureFlag_whenFlagsContextRemoved_shouldRestoreFlags() {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.removeContext(key: "flags")

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 3)
        XCTAssertNotNil(observer.context?["flags"])
    }

    func testAddFeatureFlag_whenRemovedFlagsSnapshotIsRestoredDirectly_shouldRepublishToObserver() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        let flags = try XCTUnwrap(sut.contextDictionary["flags"] as? NSDictionary)

        sut.removeContext(key: "flags")
        sut.contextDictionary["flags"] = flags
        XCTAssertNil(observer.context?["flags"])
        XCTAssertEqual(observer.setContextInvocations, 2)

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.context?["flags"] as NSDictionary?, flags)
        sut.addFeatureFlag(name: "checkout", result: true)
        XCTAssertEqual(observer.setContextInvocations, 3, "Only the first evaluation after restoration should republish")
    }

    func testClear_whenFlagIsAddedDuringReset_shouldClearItFromScopeAndObserver() {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        // The user reset callback lets us publish a flag before clear() notifies the observer.
        sut.configureUserPersistence { [weak sut] _ in
            sut?.addFeatureFlag(name: "checkout", result: true)
        }

        // -- Act --
        sut.clear()

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 1)
        XCTAssertEqual(observer.clearInvocations, 1)
        XCTAssertNil(observer.context?["flags"])
        XCTAssertNil(sut.context()["flags"])
    }

    func testClear_whenFlagIsReevaluatedBetweenObservers_shouldRestoreCrashContext() throws {
        // -- Arrange --
        let sut = Scope()
        let first = fixture.observer
        let last = fixture.observer
        sut.add(first)
        sut.add(SentryKSCrash.Scope.Observer(maxBreadcrumbs: 5))
        defer { sentrycrash_scopesync_reset() }
        sut.add(last)
        first.beforeClear = { [weak sut] in
            sut?.addFeatureFlag(name: "checkout", result: true)
        }
        last.beforeClear = { [weak sut] in
            sut?.addFeatureFlag(name: "checkout", result: true)
        }

        // -- Act --
        sut.clear()

        // -- Assert --
        XCTAssertEqual(try serializeFeatureFlagValues(from: sut).first?["result"] as? Bool, true)
        XCTAssertEqual(try crashFeatureFlagValues().first?["result"] as? Bool, true)
    }

    func testClear_whenResetsOverlap_shouldRestoreCrashContext() throws {
        // -- Arrange --
        let sut = Scope()
        let first = fixture.observer
        let last = fixture.observer
        sut.add(first)
        sut.add(SentryKSCrash.Scope.Observer(maxBreadcrumbs: 5))
        defer { sentrycrash_scopesync_reset() }
        sut.add(last)
        first.beforeClear = { [weak sut, weak first, weak last] in
            first?.beforeClear = nil
            sut?.clear()
            // The inner reset has finished, but the outer one still has observers to clear.
            sut?.addFeatureFlag(name: "checkout", result: true)
            last?.beforeClear = { [weak sut] in
                sut?.addFeatureFlag(name: "checkout", result: true)
            }
        }

        // -- Act --
        sut.clear()

        // -- Assert --
        XCTAssertEqual(try serializeFeatureFlagValues(from: sut).first?["result"] as? Bool, true)
        XCTAssertEqual(try crashFeatureFlagValues().first?["result"] as? Bool, true)
    }

    func testAddFeatureFlag_whenObserverClearOvertakesPublication_shouldRestoreUnchangedFlag() {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        let clearStarted = expectation(description: "Scope reset has reached the observer")
        let clearFinished = expectation(description: "Scope clear has returned")
        let flagPublished = DispatchSemaphore(value: 0)
        observer.beforeClear = {
            clearStarted.fulfill()
            XCTAssertEqual(flagPublished.wait(timeout: .now() + 5), .success, "Flag publication was blocked by observer clear")
        }
        DispatchQueue.global().async {
            sut.clear()
            clearFinished.fulfill()
        }
        wait(for: [clearStarted], timeout: 5)
        sut.addFeatureFlag(name: "checkout", result: true)
        flagPublished.signal()
        wait(for: [clearFinished], timeout: 5)

        let expected: [[String: AnyHashable]] = [["flag": "checkout", "result": true]]
        XCTAssertEqual(sut.context()["flags"]?["values"] as? [[String: AnyHashable]], expected)

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.context?["flags"]?["values"] as? [[String: AnyHashable]], expected)
        sut.addFeatureFlag(name: "checkout", result: true)
        XCTAssertEqual(observer.setContextInvocations, 2, "Only the first evaluation after clear should republish")
    }

    func testAddFeatureFlag_whenClearLeavesObserversWithDifferentFlags_shouldPublishRemovalOnce() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5, maxFeatureFlags: 0)
        let first = fixture.observer
        let second = fixture.observer
        scope.add(first)
        scope.add(second)
        second.beforeClear = { [weak scope] in
            // The first observer has already cleared; the second is about to clear.
            scope?.setContext(value: ["custom": true], key: "flags")
        }
        scope.clear()
        XCTAssertEqual(first.context?["flags"]?["custom"] as? Bool, true)
        XCTAssertNil(second.context?["flags"])
        scope.contextDictionary.removeObject(forKey: "flags")

        // -- Act --
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertNil(first.context?["flags"])
        XCTAssertEqual(first.setContextInvocations, 2)
        XCTAssertEqual(second.setContextInvocations, 2)
    }

    func testAddFeatureFlag_whenScopeCleared_shouldRestoreFlags() {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.clear()

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 2)
        XCTAssertNotNil(observer.context?["flags"])
    }

    func testAddFeatureFlag_whenFlagsCleared_shouldNotifyNextEvaluation() {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.clearFeatureFlags()

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 3)
        XCTAssertNotNil(observer.context?["flags"])
    }

    func testAddFeatureFlag_whenClonedScopeReevaluatesNewestFlag_shouldNotify() {
        // -- Arrange --
        let scope = Scope()
        scope.addFeatureFlag(name: "checkout", result: true)
        let cloned = Scope(scope: scope)
        let observer = fixture.observer
        cloned.add(observer)

        // -- Act --
        cloned.addFeatureFlag(name: "checkout", result: true)
        cloned.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        XCTAssertEqual(observer.setContextInvocations, 1)
        XCTAssertNotNil(observer.context?["flags"])
    }

    func testAddFeatureFlag_whenObserverAddedAfterPublication_shouldRepublishUnchangedFlagOnce() {
        // -- Arrange --
        let sut = Scope()
        let first = fixture.observer
        sut.add(first)
        sut.addFeatureFlag(name: "checkout", result: true)
        // An observer seeded before it was registered can miss a publication in between.
        let second = fixture.observer
        sut.add(second)

        // -- Act --
        sut.addFeatureFlag(name: "checkout", result: true)
        sut.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        let expected: [[String: AnyHashable]] = [["flag": "checkout", "result": true]]
        XCTAssertEqual(second.context?["flags"]?["values"] as? [[String: AnyHashable]], expected)
        XCTAssertEqual(second.setContextInvocations, 1)
        XCTAssertEqual(first.setContextInvocations, 2)
    }

    func testScopeObserver_clearFeatureFlags_shouldRemoveFlagsContext() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        sut.addFeatureFlag(name: "checkout", result: true)

        sut.clearFeatureFlags()

        XCTAssertNil(observer.context?["flags"])
    }

    func testScopeObserver_setDist() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let dist = "dist"
        sut.setDist(dist)
        
        XCTAssertEqual(dist, observer.dist)
    }
    
    func testScopeObserver_setEnvironment() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let environment = "environment"
        sut.setEnvironment(environment)
        
        XCTAssertEqual(environment, observer.environment)
    }
    
    func testScopeObserver_setFingerprint() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let fingerprint = ["finger", "print"]
        sut.setFingerprint(fingerprint)
        
        XCTAssertEqual(fingerprint, observer.fingerprint)
    }
    
    func testScopeObserver_setLevel() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let level = SentryLevel.info
        sut.setLevel(level)
        
        XCTAssertEqual(level, observer.level)
    }
    
    func testScopeObserver_setAttributes() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        sut.setAttribute(value: "my-attribute", key: "key-string")
        sut.setAttribute(value: false, key: "key-bool")
        sut.setAttribute(value: 1.5, key: "key-double")
        sut.setAttribute(value: 4, key: "key-integer")
        
        XCTAssertEqual([
            "key-string": "my-attribute",
            "key-bool": false,
            "key-double": 1.5,
            "key-integer": 4
        ] as [String: AnyHashable], try XCTUnwrap(sut.attributes as? [String: AnyHashable]))
    }
    
    func testScopeObserver_addBreadcrumb() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let crumb = TestData.crumb
        sut.addBreadcrumb(crumb)
        sut.addBreadcrumb(crumb)
        
        XCTAssertEqual(
            [
                try XCTUnwrap(crumb.serialize() as? [String: AnyHashable]),
                try XCTUnwrap(crumb.serialize() as? [String: AnyHashable])
            ],
            observer.crumbs
        )
    }

    func testPerformWithBreadcrumbsLocked_whenSeedingThenAddingObserver_shouldReplayExistingThenAcceptNewOnce() throws {
        // -- Arrange --
        let sut = Scope()
        let existing = TestData.crumb
        existing.message = "existing"
        sut.addBreadcrumb(existing)
        let observer = fixture.observer

        // -- Act --
        sut.performWithBreadcrumbsLocked {
            for breadcrumb in sut.breadcrumbs() {
                observer.addSerializedBreadcrumb(breadcrumb.serialize())
            }
            sut.add(observer)
        }
        let live = TestData.crumb
        live.message = "live"
        sut.addBreadcrumb(live)

        // -- Assert --
        XCTAssertEqual(
            [
                try XCTUnwrap(existing.serialize() as? [String: AnyHashable]),
                try XCTUnwrap(live.serialize() as? [String: AnyHashable])
            ],
            observer.crumbs
        )
    }

    func testScopeObserver_clearBreadcrumb() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        sut.clearBreadcrumbs()
        sut.clearBreadcrumbs()
        
        XCTAssertEqual(2, observer.clearBreadcrumbInvocations)
    }
    
    func testScopeObserver_setSpan_SetsTraceContext() throws {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let transaction = fixture.transaction
        sut.span = transaction

        let traceContext = try XCTUnwrap(observer.traceContext)
        let serializedTransaction = (try XCTUnwrap(transaction as? SentrySpanInternal)).serialize()

        var expectedKeys = Set(serializedTransaction.keys)
        // The transaction doesn't serialize the status when it's undefined, but the trace context sets it to OK.
        expectedKeys.insert("status")

        XCTAssertEqual(Set(traceContext.keys), expectedKeys)

        XCTAssertEqual(serializedTransaction["trace_id"] as? String, traceContext["trace_id"] as? String)
        XCTAssertEqual(serializedTransaction["span_id"] as? String, traceContext["span_id"] as? String)
        XCTAssertEqual(serializedTransaction["op"] as? String, traceContext["op"] as? String)
        XCTAssertEqual(serializedTransaction["origin"] as? String, traceContext["origin"] as? String)
        XCTAssertEqual(serializedTransaction["type"] as? String, traceContext["type"] as? String)
        XCTAssertEqual(serializedTransaction["start_timestamp"] as? Double, traceContext["start_timestamp"] as? Double)
        XCTAssertEqual(serializedTransaction["timestamp"] as? Double, traceContext["timestamp"] as? Double)
        XCTAssertEqual(traceContext["status"] as? String, "ok")
    }

    func testScopeObserver_setSpanToNil_SetsTraceContextToPropagationContext() throws {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        sut.span = fixture.transaction
        sut.span = nil
        
        let traceContext = try XCTUnwrap(observer.traceContext)

        XCTAssertEqual(2, traceContext.count)
        XCTAssertEqual(sut.propagationContext.traceId.sentryIdString, traceContext["trace_id"] as? String)
        XCTAssertEqual(sut.propagationContext.spanId.sentrySpanIdString, traceContext["span_id"] as? String)
    }
    
    func testScopeObserver_clear() {
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        sut.clear()
        sut.clear()
        
        XCTAssertEqual(2, observer.clearInvocations)
    }
    
    func testDefaultBreadcrumbCapacity() {
        let scope = Scope()
        for i in 0..<197 {
            let crumb = Breadcrumb()
            crumb.message = "\(i)"
            scope.addBreadcrumb(crumb)
        }

        let scopeSerialized = scope.serialize()
        let scopeCrumbs = scopeSerialized["breadcrumbs"] as? [[String: Any]]
        XCTAssertEqual(100, scopeCrumbs?.count ?? 0)
        
        var j = 0
        for i in 97..<197 {
            let actualMessage = scopeCrumbs?[j]["message"] as? String
            XCTAssertEqual("\(i)", actualMessage)
            
            j += 1
        }
    }
    
    func testBreadcrumbsNotFull() {
        let scope = Scope()
        for i in 0..<97 {
            let crumb = Breadcrumb()
            crumb.message = "\(i)"
            scope.addBreadcrumb(crumb)
        }

        let scopeSerialized = scope.serialize()
        let scopeCrumbs = scopeSerialized["breadcrumbs"] as? [[String: Any]]
        XCTAssertEqual(97, scopeCrumbs?.count ?? 0)
        
        for i in 0..<97 {
            let actualMessage = scopeCrumbs?[i]["message"] as? String
            XCTAssertEqual("\(i)", actualMessage)
        }
    }
    
    func testClearBreadcrumb() {
        let scope = Scope()
        scope.clearBreadcrumbs()
        for _ in 0..<101 {
            scope.addBreadcrumb(fixture.breadcrumb)
        }
        scope.clearBreadcrumbs()
        
        let scopeSerialized = scope.serialize()
        
        let scopeCrumbs = scopeSerialized["breadcrumbs"] as? [[String: Any]]
        XCTAssertEqual(0, scopeCrumbs?.count ?? 0)
    }
    
    func testModifyScopeFromDifferentThreads() {
        let scope = Scope()
        scope.add(SentryKSCrash.Scope.Observer(maxBreadcrumbs: 100))
        defer { sentrycrash_scopesync_reset() }

        testConcurrentModifications(asyncWorkItems: 10, writeLoopCount: 1_000, writeWork: { i in
            let user = User()
            user.name = "name \(i)"
            scope.setUser(user)
        })
    }

    func testRemoveContextForKey_keyNotFound_shouldNotChangeContext() {
        // -- Arrange --
        let scope = Scope()
        scope.setContext(value: ["AA": 1], key: "A")
        scope.setContext(value: ["BB": "2"], key: "B")

        // -- Act --
        scope.removeContext(key: "C")

        // -- Assert --
        let actual = scope.serialize()["context"] as? NSDictionary
        let expected: NSDictionary = ["A": ["AA": 1], "B": ["BB": "2"]]
        XCTAssertEqual(actual, expected)
    }

    func testRemoveContextForKey_keyFound_shouldRemoveKeyValuePairFromContext() {
        // -- Arrange --
        let scope = Scope()
        scope.setContext(value: ["AA": 1], key: "A")
        scope.setContext(value: ["BB": "2"], key: "B")

        // -- Act --
        scope.removeContext(key: "B")

        // -- Assert --
        let actual = scope.serialize()["context"] as? NSDictionary
        let expected: NSDictionary = ["A": ["AA": 1]]
        XCTAssertEqual(actual, expected)
    }

    func testRemoveContextForKey_keyNotFound_shouldUpdateAllObserverContexts() {
        // -- Arrange --
        let scope = Scope()
        scope.setContext(value: ["AA": 1], key: "A")
        scope.setContext(value: ["BB": "2"], key: "B")

        let observer1 = TestScopeObserver()
        scope.add(observer1)
        let observer2 = TestScopeObserver()
        scope.add(observer2)

        // -- Act --
        scope.removeContext(key: "C")

        // -- Assert --
        let expected: NSDictionary = ["A": ["AA": 1], "B": ["BB": "2"]]
        XCTAssertEqual(observer1.context as? NSDictionary, expected)
        XCTAssertEqual(observer2.context as? NSDictionary, expected)
    }

    func testRemoveContextForKey_keyFound_shouldUpdateAllObserverContexts() {
        // -- Arrange --
        let scope = Scope()
        scope.setContext(value: ["AA": 1], key: "A")
        scope.setContext(value: ["BB": "2"], key: "B")

        let observer1 = TestScopeObserver()
        scope.add(observer1)
        let observer2 = TestScopeObserver()
        scope.add(observer2)

        // -- Act --
        scope.removeContext(key: "B")

        // -- Assert --
        let expected: NSDictionary = ["A": ["AA": 1]]
        XCTAssertEqual(observer1.context as? NSDictionary, expected)
        XCTAssertEqual(observer2.context as? NSDictionary, expected)
    }

    func testScopeObserver_setPropagationContext_UpdatesTraceContext() throws {
        // -- Arrange --
        let sut = Scope()
        let observer = fixture.observer
        sut.add(observer)
        
        let traceId = SentryId(uuidString: "12345678123456781234567812345678")
        let spanId = SpanId(value: "1234567812345678")
        let propagationContext = SentryPropagationContext(traceId: traceId, spanId: spanId)
        
        // -- Act --
        sut.propagationContext = propagationContext
        
        // -- Assert -- 
        let traceContext = try XCTUnwrap(observer.traceContext)
        XCTAssertEqual(2, traceContext.count)
        XCTAssertEqual(traceId.sentryIdString, traceContext["trace_id"] as? String)
        XCTAssertEqual(spanId.sentrySpanIdString, traceContext["span_id"] as? String)
    }

    func testGetCasedInternalSpan_SpanIsNil() {
        // -- Arrange --
        let scope = Scope()

        // -- Act --
        let span = scope.getCastedInternalSpan()

        // -- Assert --
        XCTAssertNil(span)
    }

#if os(macOS)
    // We test this only on macOS because the SentrySpan init methods require a frames tracker.
    // As we're testing simple logic here, we can skip the other platforms.
    func testGetCasedInternalSpan_SpanIsOfInternalTypeSpan() throws {
        // -- Arrange --
        let scope = Scope()
        let span = SentrySpanInternal(context: SpanContext(operation: "TEST"))

        scope.span = sentrySpan(from: span)

        // -- Act --
        let actualSpan = try XCTUnwrap(scope.getCastedInternalSpan())

        // -- Assert --
        XCTAssertEqual(actualSpan, span)
        XCTAssertEqual(actualSpan.spanId, span.spanId)
    }

    func testGetCasedInternalSpan_SpanIsSubClassOfInternalTypeSpan() throws {
        // -- Arrange --
        let scope = Scope()
        let span = SubClassOfSentrySpanInternal(context: SpanContext(operation: "TEST"))

        scope.span = sentrySpan(from: span)

        // -- Act --
        let actualSpan = try XCTUnwrap(scope.getCastedInternalSpan())

        // -- Assert --
        XCTAssertEqual(actualSpan, span)
        XCTAssertEqual(actualSpan.spanId, span.spanId)
    }
#endif // os(macOS)

    func testSerialize_whenSpanIsCustom_shouldUsePropagationContext() throws {
        // -- Arrange --
        let scope = Scope()
        scope.span = NotOfTypeSpan()

        // -- Act --
        let serialized = scope.serialize()

        // -- Assert --
        let trace = try XCTUnwrap(serialized["traceContext"] as? [String: String])
        XCTAssertEqual(trace, scope.propagationContext.traceContextForEvent())
    }

    func testApplyToEvent_whenSpanIsCustom_shouldUsePropagationContext() throws {
        // -- Arrange --
        let scope = Scope()
        scope.span = NotOfTypeSpan()
        let event = Event()

        // -- Act --
        scope.applyTo(event: event, maxBreadcrumbs: 0)

        // -- Assert --
        let trace = try XCTUnwrap(event.context?["trace"] as? [String: String])
        XCTAssertEqual(trace, scope.propagationContext.traceContextForEvent())
    }

    func testSerializeTransaction_whenChildIsCustom_shouldKeepOnlySDKSpans() throws {
        // -- Arrange --
        let tracer = try XCTUnwrap(fixture.transaction as? SentryTracer)
        #if os(iOS) || os(tvOS) || os(visionOS)
        let sdkSpan = SentrySpanInternal(context: SpanContext(operation: "sdk"), framesTracker: nil)
        #else
        let sdkSpan = SentrySpanInternal(context: SpanContext(operation: "sdk"))
        #endif
        let transaction = Transaction(trace: tracer, children: [NotOfTypeSpan(), sentrySpan(from: sdkSpan)])

        // -- Act --
        let serialized = transaction.serialize()

        // -- Assert --
        let spans = try XCTUnwrap(serialized["spans"] as? [[String: Any]])
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans.first?["span_id"] as? String, sdkSpan.spanId.sentrySpanIdString)
    }

    func testGetCasedInternalSpan_SpanIsOfDifferentType() {
        // -- Arrange --
        let scope = Scope()
        let span = NotOfTypeSpan()

        scope.span = span

        // -- Act --
        let actualSpan = scope.getCastedInternalSpan()

        // -- Assert --
        XCTAssertNil(actualSpan)
    }
    
    func testSetStringAttribute() {
        let scope = Scope()
        
        scope.setAttribute(value: "test-string", key: "a-string-key")
        
        XCTAssertEqual(try XCTUnwrap(scope.attributes["a-string-key"] as? String), "test-string")
    }
    
    func testSetStringAttributeAgainChangesValue() {
        let scope = Scope()
        
        scope.setAttribute(value: "test-string", key: "a-string-key")
        
        XCTAssertEqual(try XCTUnwrap(scope.attributes["a-string-key"] as? String), "test-string")
        
        scope.setAttribute(value: "another-string", key: "a-string-key")
        
        XCTAssertEqual(try XCTUnwrap(scope.attributes["a-string-key"] as? String), "another-string")
    }

    func testSetBoolAttribute() {
        let scope = Scope()
        
        scope.setAttribute(value: true, key: "a-bool-key")
        scope.setAttribute(value: false, key: "a-bool-key-false")

        XCTAssertEqual(try XCTUnwrap(scope.attributes["a-bool-key-false"] as? Bool), false)
        XCTAssertEqual(try XCTUnwrap(scope.attributes["a-bool-key"] as? Bool), true)
    }

    func testSetDoubleAttribute() {
        let scope = Scope()
        
        scope.setAttribute(value: 1.4728, key: "a-double-key")
        
        XCTAssertEqual(try XCTUnwrap(scope.attributes["a-double-key"] as? Double), 1.4728)
    }

    func testSetIntegerAttribute() {
        let scope = Scope()
        
        scope.setAttribute(value: 4, key: "an-integer-key")
        
        XCTAssertEqual(try XCTUnwrap(scope.attributes["an-integer-key"] as? Int), 4)
    }

    func testRemoveAttribute() {
        let scope = Scope()
        
        scope.setAttribute(value: "test-string", key: "a-key")
        
        scope.removeAttribute(key: "a-key")

        XCTAssertNil(scope.attributes["a-key"])
    }
    
    func testRemoveNotExistingAttributeDoesNotCrash() {
        let scope = Scope()
        
        // This should not crash
        scope.removeAttribute(key: "an-invalid-key")

        XCTAssertTrue(scope.attributes.isEmpty)
    }

    private class TestScopeObserver: NSObject, SentryScopeObserver {
        var tags: [String: String]?
        func setTags(_ tags: [String: String]?) {
            self.tags = tags
        }
        
        var extras: [String: Any]?
        func setExtras(_ extras: [String: Any]?) {
            self.extras = extras
        }
        
        var context: [String: [String: Any]]?
        var onNextContext: (() -> Void)?
        var setContextInvocations = 0
        func setContext(_ context: [String: [String: Any]]?) {
            setContextInvocations += 1
            self.context = context
            let callback = onNextContext
            onNextContext = nil
            callback?()
        }
        
        var traceContext: [String: Any]?
        func setTraceContext(_ traceContext: [String: Any]?) {
            self.traceContext = traceContext
        }
        
        var dist: String?
        func setDist(_ dist: String?) {
            self.dist = dist
        }
        
        var environment: String?
        func setEnvironment(_ environment: String?) {
            self.environment = environment
        }
        
        var fingerprint: [String]?
        func setFingerprint(_ fingerprint: [String]?) {
            self.fingerprint = fingerprint
        }
        
        var level: SentryLevel?
        func setLevel(_ level: SentryLevel) {
            self.level = level
        }
        
        var crumbs: [[String: AnyHashable]] = []
        func addSerializedBreadcrumb(_ crumb: [String: Any]) {
            guard let typedCrumb = crumb as? [String: AnyHashable] else {
                return
            }
            crumbs.append(typedCrumb)
        }

        var clearBreadcrumbInvocations = 0
        func clearBreadcrumbs() {
            clearBreadcrumbInvocations += 1
        }
        
        var beforeClear: (() -> Void)?
        var clearInvocations = 0
        func clear() {
            beforeClear?()
            clearInvocations += 1
            context = nil
        }
        
        var user: User?
        func setUser(_ user: User?) {
            self.user = user
        }
        
        var attributes: [String: Any]?
        func setAttributes(_ attributes: [String: Any]?) {
            self.attributes = attributes
        }
    }

    /// A scope observer that simulates the behavior of SentryWatchdogTerminationScopeObserver:
    /// it captures the received collection and iterates it asynchronously on a background queue.
    /// Before the fix, the scope passed mutable collections directly, so this async iteration
    /// would race with concurrent mutations — triggering EXC_BAD_ACCESS.
    private class AsyncIteratingObserver: NSObject, SentryScopeObserver {
        private let queue = DispatchQueue(label: "AsyncIteratingObserver", attributes: .concurrent)

        func setTags(_ tags: [String: String]?) {
            guard let tags = tags else { return }
            queue.async { _ = tags.map { "\($0.key)=\($0.value)" } }
        }

        func setExtras(_ extras: [String: Any]?) {
            guard let extras = extras else { return }
            queue.async { _ = extras.map { "\($0.key)=\($0.value)" } }
        }

        func setContext(_ context: [String: [String: Any]]?) {
            guard let context = context else { return }
            queue.async { _ = context.map { "\($0.key)=\($0.value)" } }
        }

        func setFingerprint(_ fingerprint: [String]?) {
            guard let fingerprint = fingerprint else { return }
            queue.async { _ = fingerprint.joined(separator: ",") }
        }

        func setAttributes(_ attributes: [String: Any]?) {
            guard let attributes = attributes else { return }
            queue.async { _ = attributes.map { "\($0.key)=\($0.value)" } }
        }

        func setUser(_ user: User?) {}
        func setDist(_ dist: String?) {}
        func setEnvironment(_ environment: String?) {}
        func setLevel(_ level: SentryLevel) {}
        func setTraceContext(_ traceContext: [String: Any]?) {}
        func addSerializedBreadcrumb(_ crumb: [String: Any]) {}
        func clearBreadcrumbs() {}
        func clear() {}
    }

    /// Captures the raw NSDictionary/NSArray references passed to observer methods
    /// so tests can verify identity (pointer) differs from the internal mutable collection.
    private class IdentityCapturingObserver: NSObject, SentryScopeObserver {
        var lastContext: NSDictionary?
        func setContext(_ context: [String: [String: Any]]?) {
            lastContext = context as NSDictionary?
        }

        var lastTags: NSDictionary?
        func setTags(_ tags: [String: String]?) {
            lastTags = tags as NSDictionary?
        }

        var lastExtras: NSDictionary?
        func setExtras(_ extras: [String: Any]?) {
            lastExtras = extras as NSDictionary?
        }

        var lastFingerprint: NSArray?
        func setFingerprint(_ fingerprint: [String]?) {
            lastFingerprint = fingerprint as NSArray?
        }

        func setUser(_ user: User?) {}
        func setDist(_ dist: String?) {}
        func setEnvironment(_ environment: String?) {}
        func setLevel(_ level: SentryLevel) {}
        func setTraceContext(_ traceContext: [String: Any]?) {}
        func setAttributes(_ attributes: [String: Any]?) {}
        func addSerializedBreadcrumb(_ crumb: [String: Any]) {}
        func clearBreadcrumbs() {}
        func clear() {}
    }

    // MARK: - overlayOnEvent

    func testOverlay_tagsAreMerged_currentWins() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setTag(value: "global", key: "global_only")
        globalScope.setTag(value: "global", key: "shared")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setTag(value: "current", key: "current_only")
        currentScope.setTag(value: "current", key: "shared")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.tags?["global_only"], "global")
        XCTAssertEqual(event.tags?["current_only"], "current")
        XCTAssertEqual(event.tags?["shared"], "current")
    }

    func testOverlay_extrasAreMerged_currentWins() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setExtra(value: "global", key: "shared")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setExtra(value: "current", key: "shared")
        currentScope.setExtra(value: "current", key: "new")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.extra?["shared"] as? String, "current")
        XCTAssertEqual(event.extra?["new"] as? String, "current")
    }

    func testOverlay_currentUserOverridesGlobal() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setUser(User(userId: "global"))
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setUser(User(userId: "current"))
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.user?.userId, "current")
    }

    func testOverlay_globalUserPreservedWhenCurrentNotSet() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setUser(User(userId: "global"))
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.user?.userId, "global")
    }

    func testOverlay_breadcrumbsAreMerged() {
        let event = Event()
        let globalScope = Scope()
        let crumb1 = Breadcrumb()
        crumb1.message = "global"
        globalScope.addBreadcrumb(crumb1)
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        let crumb2 = Breadcrumb()
        crumb2.message = "current"
        currentScope.addBreadcrumb(crumb2)
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.breadcrumbs?.count, 2)
        let messages = event.breadcrumbs?.compactMap(\.message)
        XCTAssertTrue(messages?.contains("global") ?? false)
        XCTAssertTrue(messages?.contains("current") ?? false)
    }

    func testOverlay_breadcrumbsRespectsMaxBreadcrumbs_dropsOldest() {
        let event = Event()
        let globalScope = Scope()
        let crumb1 = Breadcrumb()
        crumb1.message = "g1"
        globalScope.addBreadcrumb(crumb1)
        let crumb2 = Breadcrumb()
        crumb2.message = "g2"
        globalScope.addBreadcrumb(crumb2)
        globalScope.applyTo(event: event, maxBreadcrumbs: 2)

        let currentScope = Scope()
        let crumb3 = Breadcrumb()
        crumb3.message = "current"
        currentScope.addBreadcrumb(crumb3)
        currentScope.overlay(on: event, maxBreadcrumb: 2)

        let messages = event.breadcrumbs?.compactMap(\.message) ?? []
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages, ["g2", "current"], "Should drop oldest (g1) and keep most recent")
    }

    func testApplyToEvent_whenScopeHasMoreBreadcrumbsThanMax_shouldKeepNewest() {
        // -- Arrange --
        let scope = Scope(maxBreadcrumbs: 5)
        for i in 0..<5 {
            let crumb = Breadcrumb()
            crumb.message = "\(i)"
            scope.addBreadcrumb(crumb)
        }
        let event = Event()

        // -- Act --
        scope.applyTo(event: event, maxBreadcrumbs: 2)

        // -- Assert --
        XCTAssertEqual(event.breadcrumbs?.compactMap(\.message), ["3", "4"])
    }

    func testOverlay_clonedScope_breadcrumbsDeduplicatedByIdentity() {
        let event = Event()
        let globalScope = Scope()
        let sharedCrumb = Breadcrumb()
        sharedCrumb.message = "shared"
        globalScope.addBreadcrumb(sharedCrumb)
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope(scope: globalScope)
        let extraCrumb = Breadcrumb()
        extraCrumb.message = "extra"
        currentScope.addBreadcrumb(extraCrumb)
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        let messages = event.breadcrumbs?.compactMap(\.message) ?? []
        XCTAssertEqual(messages.filter { $0 == "shared" }.count, 1)
        XCTAssertTrue(messages.contains("extra"))
    }

    func testOverlay_fingerprintOverrides() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setFingerprint(["global"])
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setFingerprint(["current"])
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.fingerprint, ["current"])
    }

    func testOverlay_distOverrides() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setDist("global-dist")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setDist("current-dist")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.dist, "current-dist")
    }

    func testOverlay_environmentOverrides() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setEnvironment("production")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setEnvironment("staging")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.environment, "staging")
    }

    func testOverlay_levelOverrides() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setLevel(.warning)
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setLevel(.error)
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(event.level, .error)
    }

    func testOverlay_contextIsDeepMerged() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setContext(value: ["a": "1", "b": "2"], key: "shared")
        globalScope.setContext(value: ["x": "y"], key: "global_only")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setContext(value: ["a": "overridden", "c": "3"], key: "shared")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        let shared = contextEntry(event.context?["shared"])
        XCTAssertEqual(shared?["a"] as? String, "overridden")
        XCTAssertEqual(shared?["b"] as? String, "2")
        XCTAssertEqual(shared?["c"] as? String, "3")
        XCTAssertNotNil(event.context?["global_only"])
    }

    func testOverlay_doesNotMutateGlobalScope() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setTag(value: "global", key: "key")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setTag(value: "current", key: "key")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertEqual(globalScope.tags["key"], "global")
    }

    func testOverlay_doesNotMutateCurrentScope() {
        let event = Event()
        let globalScope = Scope()
        globalScope.setTag(value: "global", key: "global_key")
        globalScope.applyTo(event: event, maxBreadcrumbs: 100)

        let currentScope = Scope()
        currentScope.setTag(value: "current", key: "current_key")
        currentScope.overlay(on: event, maxBreadcrumb: 100)

        XCTAssertNil(currentScope.tags["global_key"])
    }
}

// A minimal dummy Span implementation that is not SentrySpan.
private final class NotOfTypeSpan: NSObject, Span {

    init(traceId: SentryId = SentryId()) {
        self.traceId = traceId
    }

    // MARK: - Properties required by Span (set to neutral values)
    var traceId: SentryId = SentryId()
    var spanId: SpanId = SpanId()
    var parentSpanId: SpanId?
    var sampled: SentrySampleDecision = .undecided
    var operation: String = ""
    var origin: String = ""
    var spanDescription: String?
    var status: SentrySpanStatus = .undefined
    var timestamp: Date?
    var startTimestamp: Date?
    var data: [String: Any] { [:] }
    var tags: [String: String] { [:] }
    var isFinished: Bool { false }
    var traceContext: TraceContext? { nil }

    // MARK: - Methods required by Span (no-ops)
    func startChild(operation: String) -> Span { return self }
    func startChild(operation: String, description: String?) -> Span { return self }
    func setData(value: Any?, key: String) {}
    func removeData(key: String) {}
    func setTag(value: String, key: String) {}
    func removeTag(key: String) {}
    func setMeasurement(name: String, value: NSNumber) {}
    func setMeasurement(name: String, value: NSNumber, unit: MeasurementUnit) {}
    func finish() {}
    func finish(status: SentrySpanStatus) {}
    func toTraceHeader() -> TraceHeader { return TraceHeader(trace: traceId, spanId: spanId, sampled: sampled) }
    func baggageHttpHeader() -> String? { return nil }

}

private final class SubClassOfSentrySpanInternal: SentrySpanInternal {}
// swiftlint:enable file_length
