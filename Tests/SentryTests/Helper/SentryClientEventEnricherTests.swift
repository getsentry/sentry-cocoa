@_spi(Private) @testable import Sentry
import XCTest

final class SentryClientEventEnricherTests: XCTestCase {

    func testSetSdk_whenEventHasNoSdk_shouldSetSdkFromOptions() {
        // -- Arrange --
        let event = Event()

        // -- Act --
        SentryClientEventEnricher.setSdk(on: event, options: Options())

        // -- Assert --
        XCTAssertEqual(event.sdk?["name"] as? String, SentryMeta.sdkName)
        XCTAssertEqual(event.sdk?["version"] as? String, SentryMeta.versionString)
    }

    func testSetSdk_whenEventHasSdk_shouldKeepIt() {
        // -- Arrange --
        let event = Event()
        event.sdk = ["name": "custom"]

        // -- Act --
        SentryClientEventEnricher.setSdk(on: event, options: Options())

        // -- Assert --
        XCTAssertEqual(event.sdk?.count, 1)
        XCTAssertEqual(event.sdk?["name"] as? String, "custom")
    }

    func testSetUserIdIfNoUserSet_whenEventHasNoUser_shouldSetInstallationId() {
        // -- Arrange --
        let options = Options()
        let event = Event()

        // -- Act --
        SentryClientEventEnricher.setUserIdIfNoUserSet(on: event, options: options)

        // -- Assert --
        XCTAssertEqual(event.user?.userId, SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath))
    }

    func testSetUserIdIfNoUserSet_whenUserHasNoId_shouldKeepUserAndSetInstallationId() {
        // -- Arrange --
        let options = Options()
        let event = Event()
        let user = User()
        user.email = "user@example.com"
        event.user = user

        // -- Act --
        SentryClientEventEnricher.setUserIdIfNoUserSet(on: event, options: options)

        // -- Assert --
        XCTAssertIdentical(event.user, user)
        XCTAssertEqual(event.user?.email, "user@example.com")
        XCTAssertEqual(event.user?.userId, SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath))
    }

    func testSetUserIdIfNoUserSet_whenUserHasId_shouldKeepId() {
        // -- Arrange --
        let event = Event()
        event.user = User(userId: "my-id")

        // -- Act --
        SentryClientEventEnricher.setUserIdIfNoUserSet(on: event, options: Options())

        // -- Assert --
        XCTAssertEqual(event.user?.userId, "my-id")
    }

    func testSetUserIdIfNoUserSet_whenUserInfoCollectionDisabled_shouldNotSetUser() {
        // -- Arrange --
        let options = Options()
        options.dataCollection.userInfo = false
        let event = Event()

        // -- Act --
        SentryClientEventEnricher.setUserIdIfNoUserSet(on: event, options: options)

        // -- Assert --
        XCTAssertNil(event.user)
    }

    func testIsWatchdogTermination_whenFatalEventWithWatchdogMechanism_shouldReturnTrue() {
        // -- Arrange --
        let event = watchdogTerminationEvent()

        // -- Act & Assert --
        XCTAssertTrue(SentryClientEventEnricher.isWatchdogTermination(event, isFatalEvent: true))
    }

    func testIsWatchdogTermination_whenNotFatalEvent_shouldReturnFalse() {
        // -- Arrange --
        let event = watchdogTerminationEvent()

        // -- Act & Assert --
        XCTAssertFalse(SentryClientEventEnricher.isWatchdogTermination(event, isFatalEvent: false))
    }

    func testIsWatchdogTermination_whenMoreThanOneException_shouldReturnFalse() {
        // -- Arrange --
        let event = watchdogTerminationEvent()
        event.exceptions?.append(Exception(value: "value", type: "type"))

        // -- Act & Assert --
        XCTAssertFalse(SentryClientEventEnricher.isWatchdogTermination(event, isFatalEvent: true))
    }

    func testIsWatchdogTermination_whenOtherMechanism_shouldReturnFalse() {
        // -- Arrange --
        let event = watchdogTerminationEvent()
        event.exceptions?.first?.mechanism = Mechanism(type: "other")

        // -- Act & Assert --
        XCTAssertFalse(SentryClientEventEnricher.isWatchdogTermination(event, isFatalEvent: true))
    }

    func testApplyCultureContext_whenEventHasContext_shouldSetCulture() throws {
        // -- Arrange --
        let locale = Locale(identifier: "en_US")
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Vienna"))
        let event = Event()
        event.context = ["culture": ["custom": "value"]]

        // -- Act --
        SentryClientEventEnricher.applyCultureContext(to: event, locale: locale, timezone: timezone)

        // -- Assert --
        let culture = try XCTUnwrap(event.context?["culture"] as? [String: Any])
        XCTAssertEqual(culture["custom"] as? String, "value")
        XCTAssertEqual(culture["locale"] as? String, "en_US")
        XCTAssertEqual(culture["display_name"] as? String, locale.localizedString(forIdentifier: "en_US"))
        XCTAssertEqual(culture["timezone"] as? String, "Europe/Vienna")
        XCTAssertEqual(culture["is_24_hour_format"] as? Bool, SentryLocale.timeIs24HourFormat())
        XCTAssertNotNil(culture["calendar"])
    }

    func testApplyCultureContext_whenEventHasNoContext_shouldNotSetContext() throws {
        // -- Arrange --
        let event = Event()

        // -- Act --
        SentryClientEventEnricher.applyCultureContext(to: event, locale: Locale(identifier: "en_US"), timezone: try XCTUnwrap(TimeZone(identifier: "Europe/Vienna")))

        // -- Assert --
        XCTAssertNil(event.context)
    }

    func testRemoveExtraDeviceContext_shouldRemoveMutableDeviceAndAppValues() throws {
        // -- Arrange --
        let event = Event()
        event.context = [
            "device": [
                "free_memory": 1, "orientation": "portrait", "charging": true, "battery_level": 50,
                "thermal_state": "nominal", "hinge_status": "flat", "model": "iPhone"
            ],
            "app": ["app_memory": 2, "app_name": "name"],
            "other": ["free_memory": 3]
        ]

        // -- Act --
        SentryClientEventEnricher.removeExtraDeviceContext(from: event)

        // -- Assert --
        let device = try XCTUnwrap(event.context?["device"] as? [String: Any])
        XCTAssertEqual(Array(device.keys), ["model"])
        let app = try XCTUnwrap(event.context?["app"] as? [String: Any])
        XCTAssertEqual(Array(app.keys), ["app_name"])
        let other = try XCTUnwrap(event.context?["other"] as? [String: Any])
        XCTAssertEqual(other["free_memory"] as? Int, 3)
    }

    func testRemoveExtraDeviceContext_whenNoDeviceOrApp_shouldNotAddThem() {
        // -- Arrange --
        let event = Event()
        event.context = ["other": ["key": "value"]]

        // -- Act --
        SentryClientEventEnricher.removeExtraDeviceContext(from: event)

        // -- Assert --
        XCTAssertEqual(event.context?.dictionary as? NSDictionary, ["other": ["key": "value"]])
    }

    private func watchdogTerminationEvent() -> Event {
        let exception = Exception(value: "value", type: "type")
        exception.mechanism = Mechanism(type: SentryWatchdogTerminationConstants.MechanismType)
        let event = Event(level: .fatal)
        event.exceptions = [exception]
        return event
    }
}
