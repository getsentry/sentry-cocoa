#if SWIFT_PACKAGE
#if !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
#else
@_spi(Private) import Sentry
#endif
import _SentryPrivate
import XCTest

class SentryAppStateTests: XCTestCase {

    func testSerialize() {
        let appState = TestData.appState
        
        let actual = appState.serialize()
        
        XCTAssertEqual(appState.releaseName, actual["release_name"] as? String)
        XCTAssertEqual(appState.osVersion, actual["os_version"] as? String)
        XCTAssertEqual(appState.isDebugging, actual["is_debugging"] as? Bool)
        XCTAssertEqual(sentry_toIso8601String(appState.systemBootTimestamp), actual["system_boot_timestamp"] as? String)
        XCTAssertEqual(appState.isActive, actual["is_active"] as? Bool)
        XCTAssertEqual(appState.wasTerminated, actual["was_terminated"] as? Bool)
        #if SDK_V10
        XCTAssertNil(actual["is_anr_ongoing"])
        #else
        XCTAssertEqual(appState.isANROngoing, actual["is_anr_ongoing"] as? Bool)
        #endif
        XCTAssertEqual(appState.isSDKRunning, actual["is_sdk_running"] as? Bool)
    }
    
    func testSerialize_ReleaseNameIsNil_DoesNotAddReleaseName() {
        let appState = SentryAppState(releaseName: nil, osVersion: "14.4.1", vendorId: TestData.someUUID, isDebugging: false, systemBootTimestamp: TestData.timestamp)
        
        let actual = appState.serialize()
        
        XCTAssertNil(actual["release_name"])
    }
    
    func testInitWithJSON_ReleaseNameIsNil_DoesNotAddReleaseName() {
        let appState = SentryAppState(releaseName: nil, osVersion: "14.4.1", vendorId: TestData.someUUID, isDebugging: false, systemBootTimestamp: TestData.timestamp)
        
        let actual = SentryAppState(jsonObject: appState.serialize())
        
        XCTAssertNil(actual?.releaseName)
    }
    
    func testInitWithJSON_AllFields() throws {
        let appState = TestData.appState
        
        let releaseName = try XCTUnwrap(appState.releaseName)
        var dict = [
            "release_name": releaseName,
            "os_version": appState.osVersion,
            "vendor_id": appState.vendorId ?? "",
            "is_debugging": appState.isDebugging,
            "system_boot_timestamp": sentry_toIso8601String(appState.systemBootTimestamp),
            "is_active": appState.isActive,
            "was_terminated": appState.wasTerminated,
            "is_sdk_running": appState.isSDKRunning
        ] as [String: Any]
        
        #if !SDK_V10
        dict["is_anr_ongoing"] = appState.isANROngoing
        #endif

        let actual = SentryAppState(jsonObject: dict)
        
        XCTAssertEqual(appState, actual)
    }
    
    func testInitWithJSON_IfJsonMissesField_AppStateIsNil() {
        withValue { $0["os_version"] = nil }
        #if !os(macOS)
        withValue { $0["vendor_id"] = nil }
        #endif
        withValue { $0["is_debugging"] = nil }
        withValue { $0["system_boot_timestamp"] = nil }
        withValue { $0["is_active"] = nil }
        withValue { $0["was_terminated"] = nil }
        #if !SDK_V10
        withValue { $0["is_anr_ongoing"] = nil }
        #endif
    }

    func testInitWithJSON_IfJsonContainsWrongField_AppStateIsNil() {
        withValue { $0["release_name"] = 0 }
        withValue { $0["os_version"] = nil }
        withValue { $0["vendor_id"] = 0 }
        withValue { $0["is_debugging"] = "" }
        withValue { $0["system_boot_timestamp"] = "" }
        withValue { $0["is_active"] = "" }
        withValue { $0["was_terminated"] = "" }
        #if !SDK_V10
        withValue { $0["is_anr_ongoing"] = "" }
        #endif
    }
    
    #if SDK_V10
    func testInitWithJSON_whenANRFlagMissing_shouldLoadAppState() throws {
        // -- Arrange --
        var serialized = TestData.appState.serialize()
        serialized.removeValue(forKey: "is_anr_ongoing")

        // -- Act --
        let actual = try XCTUnwrap(SentryAppState(jsonObject: serialized))

        // -- Assert --
        XCTAssertEqual(actual.serialize() as NSDictionary, serialized as NSDictionary)
    }

    func testInitWithJSON_whenLegacyANRFlagPresent_shouldIgnoreFlag() throws {
        // -- Arrange --
        let expected = TestData.appState.serialize()
        var serialized = expected
        serialized["is_anr_ongoing"] = true

        // -- Act --
        let actual = try XCTUnwrap(SentryAppState(jsonObject: serialized))

        // -- Assert --
        XCTAssertEqual(actual.serialize() as NSDictionary, expected as NSDictionary)
        XCTAssertNil(actual.serialize()["is_anr_ongoing"])
    }
    #endif

    func testSerialize_whenRunIdIsSet_shouldAddRunId() {
        // -- Arrange --
        let appState = SentryAppState(releaseName: nil, osVersion: "14.4.1", vendorId: TestData.someUUID, isDebugging: false, systemBootTimestamp: TestData.timestamp, runId: SentryCurrentRun.ID(rawValue: "run-id"))

        // -- Act --
        let actual = appState.serialize()

        // -- Assert --
        XCTAssertEqual(actual["run_id"] as? String, "run-id")
    }

    func testSerialize_whenRunIdIsNil_shouldNotAddRunId() {
        // -- Arrange --
        let appState = SentryAppState(releaseName: nil, osVersion: "14.4.1", vendorId: TestData.someUUID, isDebugging: false, systemBootTimestamp: TestData.timestamp)

        // -- Act --
        let actual = appState.serialize()

        // -- Assert --
        XCTAssertNil(actual["run_id"])
    }

    func testInitWithJSON_whenRunIdIsSet_shouldReadRunId() throws {
        // -- Arrange --
        let appState = SentryAppState(releaseName: nil, osVersion: "14.4.1", vendorId: TestData.someUUID, isDebugging: false, systemBootTimestamp: TestData.timestamp, runId: SentryCurrentRun.ID(rawValue: "run-id"))

        // -- Act --
        let actual = try XCTUnwrap(SentryAppState(jsonObject: appState.serialize()))

        // -- Assert --
        XCTAssertEqual(actual.runId, SentryCurrentRun.ID(rawValue: "run-id"))
    }

    func testInitWithJSON_whenRunIdIsMissing_shouldKeepAppStateWithoutRunId() throws {
        // -- Arrange --
        // App states written by SDK versions without a run ID have no run_id field.
        var serialized = TestData.appState.serialize()
        serialized["run_id"] = nil

        // -- Act --
        let actual = try XCTUnwrap(SentryAppState(jsonObject: serialized))

        // -- Assert --
        XCTAssertNil(actual.runId)
    }

    func testInitWithJSON_whenRunIdIsNotAString_shouldReturnNil() {
        // -- Arrange --
        var serialized = TestData.appState.serialize()
        serialized["run_id"] = 7

        // -- Act & Assert --
        XCTAssertNil(SentryAppState(jsonObject: serialized))
    }

    func testBootTimeRoundedDownToSeconds() {
        
        let date = Date(timeIntervalSince1970: 0.1)
        let expectedDate = Date(timeIntervalSince1970: 0)
        
        let sut = SentryAppState(releaseName: "", osVersion: "", vendorId: "", isDebugging: false, systemBootTimestamp: date)
        
        XCTAssertEqual(expectedDate, sut.systemBootTimestamp)
    }
    
    private func withValue(setValue: (inout [String: Any]) -> Void) {
        let expected = TestData.appState
        var serialized = expected.serialize()
        setValue(&serialized)
        XCTAssertNil(SentryAppState(jsonObject: serialized))
    }
}
