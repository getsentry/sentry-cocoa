@_spi(Private) @testable import Sentry
import XCTest

final class SentryContextsTests: XCTestCase {

    // MARK: - Raw access

    func testSubscript_whenCustomContext_shouldReadWriteAndRemove() {
        // -- Arrange --
        var sut: Contexts = ["custom": ["key": "value"], "scalar": 1]

        // -- Act --
        sut["added"] = ["a": "b"]
        sut["scalar"] = nil

        // -- Assert --
        XCTAssertEqual(sut["custom"] as? [String: String], ["key": "value"])
        XCTAssertEqual(sut["added"] as? [String: String], ["a": "b"])
        XCTAssertEqual(Set(sut.dictionary.keys), ["custom", "added"])
    }

    func testInitDictionaryLiteral_whenDuplicateNames_shouldKeepLast() {
        // -- Act --
        let sut: Contexts = ["custom": "first", "custom": "last"]

        // -- Assert --
        XCTAssertEqual(sut["custom"] as? String, "last")
    }

    func testIsEmpty() {
        XCTAssertTrue(Contexts().isEmpty)
        XCTAssertFalse(Contexts(["app": [String: Any]()]).isEmpty)
    }

    // MARK: - Typed access

    func testTypedSetter_whenUnknownKeysExist_shouldKeepThem() {
        // -- Arrange --
        var sut = Contexts(["app": ["app_version": "1.0", "custom": 42], "other": "value"])

        // -- Act --
        sut.app?.version = "2.0"

        // -- Assert --
        XCTAssertEqual(sut["app"] as? NSDictionary, ["app_version": "2.0", "custom": 42])
        XCTAssertEqual(sut["other"] as? String, "value")
    }

    func testTypedGetter_whenContextIsNotADictionary_shouldReturnNilAndKeepValue() {
        // -- Arrange --
        let sut = Contexts(["app": "not a dictionary"])

        // -- Assert --
        XCTAssertNil(sut.app)
        XCTAssertEqual(sut["app"] as? String, "not a dictionary")
    }

    func testTypedSetter_whenNil_shouldRemoveKey() {
        // -- Arrange --
        var sut = Contexts(["app": ["app_version": "1.0", "app_name": "App"], "os": ["name": "iOS"]])

        // -- Act --
        sut.app?.version = nil
        sut.os = nil

        // -- Assert --
        XCTAssertEqual(sut.dictionary as NSDictionary, ["app": ["app_name": "App"]])
    }

    func testTypedProperties_whenSet_shouldWriteProtocolKeys() {
        // -- Arrange --
        var app = Contexts.App()
        app.identifier = "io.sentry.app"
        app.name = "App"
        app.version = "1.2.3"
        app.build = "4"
        app.id = "id"
        app.buildType = "debug"
        app.startTime = "2026-01-01T00:00:00Z"
        app.startType = "cold"
        app.memory = 10
        app.isInForeground = true
        app.isActive = false
        app.viewNames = ["View"]

        var culture = Contexts.Culture()
        culture.calendar = "Gregorian"
        culture.displayName = "English"
        culture.locale = "en_US"
        culture.is24HourFormat = true
        culture.timezone = "Europe/Vienna"

        var device = Contexts.Device()
        device.family = "iOS"
        device.model = "iPhone17,1"
        device.modelId = "D93AP"
        device.architecture = "arm64e"
        device.isSimulator = false
        device.memorySize = 3
        device.freeMemory = 1
        device.usableMemory = 2
        device.batteryLevel = 50
        device.isCharging = true
        device.isLowPowerModeEnabled = false
        device.thermalState = "nominal"
        device.orientation = "portrait"
        device.screenWidthPixels = 100
        device.screenHeightPixels = 200
        device.processorCount = 6
        device.connectionType = "cellular"
        device.connectionEffectiveType = "4g"
        device.hingeStatus = "closed"
        device.isiOSAppOnMac = true
        device.isMacCatalystApp = false
        device.isiOSAppOnVisionOS = false

        var os = Contexts.OS()
        os.name = "iOS"
        os.version = "26.0"
        os.build = "23A1"
        os.kernelVersion = "Darwin"
        os.isRooted = false

        var response = Contexts.Response()
        response.statusCode = 500
        response.headers = ["h": "v"]
        response.cookies = ["c": "v"]
        response.bodySize = 12

        var runtime = Contexts.Runtime()
        runtime.name = "Mac Catalyst App"
        runtime.version = "1"
        runtime.rawDescription = "mac-catalyst-app"

        // -- Act --
        var sut = Contexts()
        sut.app = app
        sut.culture = culture
        sut.device = device
        sut.os = os
        sut.response = response
        sut.runtime = runtime

        // -- Assert --
        XCTAssertEqual(sut.dictionary as NSDictionary, [
            "app": [
                "app_identifier": "io.sentry.app", "app_name": "App", "app_version": "1.2.3",
                "app_build": "4", "app_id": "id", "build_type": "debug",
                "app_start_time": "2026-01-01T00:00:00Z", "start_type": "cold", "app_memory": 10,
                "in_foreground": true, "is_active": false, "view_names": ["View"]
            ],
            "culture": [
                "calendar": "Gregorian", "display_name": "English", "locale": "en_US",
                "is_24_hour_format": true, "timezone": "Europe/Vienna"
            ],
            "device": [
                "family": "iOS", "model": "iPhone17,1", "model_id": "D93AP", "arch": "arm64e",
                "simulator": false, "memory_size": 3, "free_memory": 1, "usable_memory": 2,
                "battery_level": 50, "charging": true, "low_power_mode": false,
                "thermal_state": "nominal", "orientation": "portrait",
                "screen_width_pixels": 100, "screen_height_pixels": 200,
                "processor_count": 6, "connection_type": "cellular",
                "connection_effective_type": "4g", "hinge_status": "closed",
                "ios_app_on_macos": true, "mac_catalyst_app": false, "ios_app_on_visionos": false
            ],
            "os": [
                "name": "iOS", "version": "26.0", "build": "23A1", "kernel_version": "Darwin",
                "rooted": false
            ],
            "response": [
                "status_code": 500, "headers": ["h": "v"], "cookies": ["c": "v"], "body_size": 12
            ],
            "runtime": [
                "name": "Mac Catalyst App", "version": "1", "raw_description": "mac-catalyst-app"
            ]
        ] as NSDictionary)
    }

    func testMerging_whenBothHaveEntry_shouldMergeRecursivelyAndPreferOther() {
        // -- Arrange --
        let sut: Contexts = ["app": ["a": 1, "nested": ["x": 1, "y": 1]], "custom": ["k": 1], "scalar": ["s": 1]]
        let other: Contexts = ["app": ["b": 2, "nested": ["y": 2]], "os": ["name": "iOS"], "scalar": "text"]

        // -- Act --
        let result = sut.merging(other)

        // -- Assert --
        XCTAssertEqual(result.dictionary as NSDictionary, [
            "app": ["a": 1, "b": 2, "nested": ["x": 1, "y": 2]],
            "custom": ["k": 1], "os": ["name": "iOS"], "scalar": "text"
        ] as NSDictionary)
    }

    func testBatteryLevel_whenSet_shouldStoreWholeNumbersAsIntegers() {
        // -- Arrange --
        var device = Contexts.Device()

        // -- Act & Assert --
        device.batteryLevel = 44
        XCTAssertEqual((device.dictionary["battery_level"] as? NSNumber).map { CFNumberIsFloatType($0) }, false)
        XCTAssertEqual(device.batteryLevel, 44)
        device.batteryLevel = 44.5
        XCTAssertEqual(device.batteryLevel, 44.5)
    }

    func testReplay_whenIdIsInvalid_shouldReturnNil() {
        // -- Arrange --
        let sut: Contexts = ["replay": ["replay_id": "someReplay"]]

        // -- Act & Assert --
        XCTAssertNil(sut.replay?.replayId)
    }

    func testSetMissingReleaseAndDist_whenMissing_shouldUseAppContext() {
        // -- Arrange --
        let event = Event()
        event.context = ["app": ["app_identifier": "io.sentry", "app_version": "1.0", "app_build": "7"]]

        // -- Act --
        event.setMissingReleaseAndDistFromAppContext()

        // -- Assert --
        XCTAssertEqual(event.releaseName, "io.sentry@1.0+7")
        XCTAssertEqual(event.dist, "7")
    }

    func testSetMissingReleaseAndDist_whenSet_shouldKeepThem() {
        // -- Arrange --
        let event = Event()
        event.releaseName = "release"
        event.dist = "dist"
        event.context = ["app": ["app_identifier": "io.sentry", "app_version": "1.0", "app_build": "7"]]

        // -- Act --
        event.setMissingReleaseAndDistFromAppContext()

        // -- Assert --
        XCTAssertEqual(event.releaseName, "release")
        XCTAssertEqual(event.dist, "dist")
    }

    func testSetAppStartType_whenAppContextExists_shouldKeepOtherValues() {
        // -- Arrange --
        let event = Event()
        event.context = ["app": ["app_name": "name"]]

        // -- Act --
        event.setAppStartType("cold")

        // -- Assert --
        XCTAssertEqual(event.context?.dictionary as? NSDictionary, ["app": ["app_name": "name", "start_type": "cold"]])
    }

    func testSetCrashReportContext_whenValuesAreValid_shouldMergeThem() {
        // -- Arrange --
        let event = Event()

        // -- Act --
        event.setCrashReportContext(
            ["app": ["app_name": "name"], "trace": ["op": "old"], "user info": ["a": 1, "b": 1]],
            traceContext: ["op": "new"],
            isInForeground: true,
            isActive: false,
            exceptionUserInfo: ["b": 2]
        )

        // -- Assert --
        XCTAssertEqual(event.context?.dictionary as? NSDictionary, [
            "app": ["app_name": "name", "in_foreground": true, "is_active": false],
            "trace": ["op": "new"],
            "user info": ["a": 1, "b": 2]
        ])
    }

    func testSetCrashReportContext_whenValuesAreMalformed_shouldIgnoreThem() {
        // -- Arrange --
        let event = Event()

        // -- Act --
        event.setCrashReportContext("a", traceContext: 1, isInForeground: "b", isActive: nil, exceptionUserInfo: [1])

        // -- Assert --
        XCTAssertEqual(event.context?.dictionary as? NSDictionary, ["app": [String: Any]()])
    }

    func testTrace_whenSampledSet_shouldWriteProtocolKey() {
        // -- Arrange --
        var trace = Contexts.Trace()
        XCTAssertNil(trace.sampled)

        // -- Act --
        trace.sampled = false

        // -- Assert --
        XCTAssertEqual(trace.dictionary["sampled"] as? Bool, false)
        XCTAssertEqual(trace.sampled, false)
    }

    func testFeatureContexts_whenSet_shouldWriteProtocolKeys() {
        // -- Arrange --
        let id = SentryId()
        var feedback = Contexts.Feedback()
        feedback.message = "It broke"
        feedback.name = "Jane"
        feedback.contactEmail = "jane@example.com"
        feedback.associatedEventId = id
        feedback.replayId = id
        feedback.source = "widget"

        var evaluation = Contexts.Flags.Evaluation()
        evaluation.flag = "new-checkout"
        evaluation.result = true
        var flags = Contexts.Flags()
        flags.values = [evaluation]

        var graphql = Contexts.GraphQL()
        graphql.operationName = "GetUser"
        var profile = Contexts.Profile()
        profile.profilerId = id
        var replay = Contexts.Replay()
        replay.replayId = id

        // -- Act --
        var sut = Contexts()
        sut.feedback = feedback
        sut.flags = flags
        sut.graphql = graphql
        sut.profile = profile
        sut.replay = replay
        sut.userInfo = ["key": "value"]

        // -- Assert --
        XCTAssertEqual(sut.dictionary as NSDictionary, [
            "feedback": [
                "message": "It broke", "name": "Jane", "contact_email": "jane@example.com",
                "associated_event_id": id.sentryIdString, "replay_id": id.sentryIdString,
                "source": "widget"
            ],
            "flags": ["values": [["flag": "new-checkout", "result": true]]],
            "graphql": ["operation_name": "GetUser"],
            "profile": ["profiler_id": id.sentryIdString],
            "replay": ["replay_id": id.sentryIdString],
            "user info": ["key": "value"]
        ] as NSDictionary)
        XCTAssertEqual(sut.feedback?.message, "It broke")
        XCTAssertEqual(sut.feedback?.associatedEventId, id)
        XCTAssertEqual(sut.flags?.values?.first?.flag, "new-checkout")
        XCTAssertEqual(sut.flags?.values?.first?.result as? Bool, true)
        XCTAssertEqual(sut.profile?.profilerId, id)
        XCTAssertEqual(sut.replay?.replayId, id)
    }

    func testTrace_whenSet_shouldRoundTripIds() {
        // -- Arrange --
        let traceId = SentryId()
        let spanId = SpanId()
        let parentSpanId = SpanId()
        var sut = Contexts(["trace": [String: Any]()])

        // -- Act --
        sut.trace?.traceId = traceId
        sut.trace?.spanId = spanId
        sut.trace?.parentSpanId = parentSpanId
        sut.trace?.operation = "ui.load"
        sut.trace?.spanDescription = "description"
        sut.trace?.origin = "manual"
        sut.trace?.status = "ok"
        sut.trace?.data = ["key": 1]

        // -- Assert --
        XCTAssertEqual(sut["trace"] as? NSDictionary, [
            "trace_id": traceId.sentryIdString,
            "span_id": spanId.sentrySpanIdString,
            "parent_span_id": parentSpanId.sentrySpanIdString,
            "op": "ui.load",
            "description": "description",
            "origin": "manual",
            "status": "ok",
            "data": ["key": 1]
        ])
        XCTAssertEqual(sut.trace?.traceId, traceId)
        XCTAssertEqual(sut.trace?.spanId, spanId)
        XCTAssertEqual(sut.trace?.parentSpanId, parentSpanId)
    }

    func testTrace_whenIdsAreInvalid_shouldReturnNil() {
        // -- Arrange --
        let sut = Contexts.Trace(["trace_id": "invalid", "span_id": "invalid"])

        // -- Assert --
        XCTAssertNil(sut.traceId)
        XCTAssertNil(sut.spanId)
    }

    // MARK: - Numbers

    func testNumbers_whenStoredWithDifferentTypes_shouldConvert() {
        // -- Arrange --
        let device = Contexts.Device([
            "memory_size": Int(1), "free_memory": NSNumber(value: UInt64.max), "usable_memory": 2.0,
            "screen_width_pixels": CGFloat(1_170), "battery_level": NSNumber(value: 85),
            "charging": NSNumber(value: true), "simulator": 1
        ])

        // -- Assert --
        XCTAssertEqual(device.memorySize, 1)
        XCTAssertEqual(device.freeMemory, UInt64.max)
        XCTAssertEqual(device.usableMemory, 2)
        XCTAssertEqual(device.screenWidthPixels, 1_170)
        XCTAssertEqual(device.batteryLevel, 85)
        XCTAssertEqual(device.isCharging, true)
        XCTAssertEqual(device.isSimulator, true)
    }

    func testNumbers_whenSet_shouldBeCastableToOtherNumericTypes() {
        // -- Arrange --
        var device = Contexts.Device()

        // -- Act --
        device.freeMemory = 1_000
        device.batteryLevel = 60

        // -- Assert --
        // Raw values were `NSNumber` before the typed properties existed, so existing casts must work.
        XCTAssertEqual(device.dictionary["free_memory"] as? Int, 1_000)
        XCTAssertEqual(device.dictionary["free_memory"] as? UInt64, 1_000)
        XCTAssertEqual(device.dictionary["battery_level"] as? Int, 60)
        XCTAssertEqual(device.dictionary["battery_level"] as? Double, 60)
    }

    func testNumbers_whenValueDoesNotFit_shouldReturnNil() {
        // -- Arrange --
        let device = Contexts.Device([
            "memory_size": -1, "free_memory": 1.5, "usable_memory": "2", "charging": "true"
        ])

        // -- Assert --
        XCTAssertNil(device.memorySize)
        XCTAssertNil(device.freeMemory)
        XCTAssertNil(device.usableMemory)
        XCTAssertNil(device.isCharging)
    }

    // MARK: - Event

    func testEventSerialize_whenTypedContextChanged_shouldSendIt() throws {
        // -- Arrange --
        let event = Event()
        event.context = ["app": ["app_version": "1.0"], "raw": 1]

        // -- Act --
        event.context?.app?.isInForeground = true
        let contexts = try XCTUnwrap(event.serialize()["contexts"] as? NSDictionary)

        // -- Assert --
        XCTAssertEqual(contexts["app"] as? NSDictionary, ["app_version": "1.0", "in_foreground": true])
        XCTAssertNotNil(contexts["raw"])
    }

    func testEventContextDictionary_whenSet_shouldUpdateContext() {
        // -- Arrange --
        let event = Event()

        // -- Act --
        event.contextDictionary = ["os": ["name": "iOS"]]

        // -- Assert --
        XCTAssertEqual(event.context?.os?.name, "iOS")

        event.contextDictionary = nil
        XCTAssertNil(event.context)
    }
}
