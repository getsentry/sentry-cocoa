#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@testable import SentryObjCCompat
import XCTest

final class SentryObjCCompatHangOptionsTests: XCTestCase {
    func testDuration_whenConfiguredWithComponents_shouldPreserveAttosecondPrecision() {
        // -- Arrange --
        let duration = SentryObjCDuration(secondsComponent: 1, attosecondsComponent: -1)
        let options = SentryObjCOptions()

        // -- Act --
        options.experimental.hangs.reportingThreshold = duration

        // -- Assert --
        let result = options.experimental.hangs.reportingThreshold
        XCTAssertEqual(result.secondsComponent, 0)
        XCTAssertEqual(result.attosecondsComponent, 999_999_999_999_999_999)
        XCTAssertEqual(options.wrapped.experimental.hangs.reportingThreshold.components.attoseconds, 999_999_999_999_999_999)
    }

    func testHangs_whenNonPositiveTimingsSetThroughWrapper_shouldApplyNativeValidation() {
        for value in [0.0, -1.0] {
            // -- Arrange --
            let options = SentryObjCOptions()

            // -- Act --
            options.experimental.hangs.profilingThreshold = .seconds(value)
            options.experimental.hangs.profilingSampleInterval = .seconds(value)
            options.experimental.hangs.reportingThreshold = .seconds(value)
            options.experimental.hangs.profilingMaxDuration = .seconds(value)

            // -- Assert --
            XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0)
            XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.05)
            XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 0)
            XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 10)
            XCTAssertEqual(options.wrapped.experimental.hangs.profilingSampleInterval, .milliseconds(50))
            XCTAssertEqual(options.wrapped.experimental.hangs.profilingMaxDuration, .seconds(10))
        }
    }

    func testHangs_whenTimingsSetThroughWrapper_shouldUpdateNativeOptions() {
        // -- Arrange --
        let options = Options()
        let wrapper = SentryObjCOptions(options)

        // -- Act --
        wrapper.experimental.hangs.profilingThreshold = .milliseconds(375)
        wrapper.experimental.hangs.profilingSampleInterval = .milliseconds(12.5)
        wrapper.experimental.hangs.reportingThreshold = .seconds(2.5)
        wrapper.experimental.hangs.profilingMaxDuration = .seconds(15)
        #if !SDK_V10
        wrapper.experimental.hangs.enableV3 = true
        #endif

        // -- Assert --
        XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.375)
        XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.0125)
        XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 2.5)
        XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 15)
        #if !SDK_V10
        XCTAssertTrue(options.experimental.hangs.enableV3)
        #endif
    }

    func testHangs_whenTimingsSetNatively_shouldReadThroughWrapper() {
        // -- Arrange --
        let options = Options()
        let wrapper = SentryObjCOptions(options)

        // -- Act --
        options.experimental.hangs.profilingThreshold = .seconds(0.375)
        options.experimental.hangs.profilingSampleInterval = .milliseconds(12.5)
        options.experimental.hangs.reportingThreshold = .seconds(2.5)
        options.experimental.hangs.profilingMaxDuration = .seconds(15)

        // -- Assert --
        XCTAssertEqual(wrapper.experimental.hangs.profilingThreshold.timeInterval, 0.375)
        XCTAssertEqual(wrapper.experimental.hangs.profilingSampleInterval.timeInterval, 0.0125)
        XCTAssertEqual(wrapper.experimental.hangs.reportingThreshold.timeInterval, 2.5)
        XCTAssertEqual(wrapper.experimental.hangs.profilingMaxDuration.timeInterval, 15)
    }

    func testBeforeSendHang_whenSetThroughTemporaryWrapper_shouldConvertEventAndHint() throws {
        // -- Arrange --
        let options = Options()
        let wrapper = SentryObjCOptions(options)
        let event = Event(level: .error)
        let hint = Hint()
        hint.attachments = [Attachment(data: Data("graph".utf8), filename: "hang.json")]
        var receivedFilename: String?
        wrapper.experimental.hangs.beforeSendHang = { event, hint in
            receivedFilename = hint.attachments.first?.filename
            event.environment = "modified"
            hint.attachments = [SentryObjCAttachment(data: Data("edited".utf8), filename: "edited.json")]
            return event
        }

        // -- Act --
        let callback = try XCTUnwrap(options.experimental.hangs.beforeSendHang)
        let result = callback(event, hint)

        // -- Assert --
        XCTAssertTrue(result === event)
        XCTAssertEqual(result?.environment, "modified")
        XCTAssertEqual(receivedFilename, "hang.json")
        XCTAssertEqual(hint.attachments.map(\.filename), ["edited.json"])
    }

    func testBeforeSendHang_whenReturningReplacement_shouldUnwrapReplacement() throws {
        // -- Arrange --
        let options = Options()
        let wrapper = SentryObjCOptions(options)
        let replacement = SentryObjCEvent(level: .warning)
        replacement.environment = "replacement"
        wrapper.experimental.hangs.beforeSendHang = { _, _ in replacement }

        // -- Act --
        let callback = try XCTUnwrap(options.experimental.hangs.beforeSendHang)
        let result = callback(Event(level: .error), Hint())

        // -- Assert --
        XCTAssertTrue(result === replacement.wrapped)
        XCTAssertEqual(result?.environment, "replacement")
    }

    func testBeforeSendHang_whenReturningNil_shouldPropagateDrop() throws {
        // -- Arrange --
        let options = Options()
        let wrapper = SentryObjCOptions(options)
        wrapper.experimental.hangs.beforeSendHang = { _, _ in nil }

        // -- Act --
        let callback = try XCTUnwrap(options.experimental.hangs.beforeSendHang)
        let result = callback(Event(level: .error), Hint())

        // -- Assert --
        XCTAssertNil(result)
    }

    func testBeforeSendHang_whenClearedThroughAnotherWrapper_shouldClearNativeCallback() {
        // -- Arrange --
        let options = Options()
        let wrapper = SentryObjCOptions(options)
        wrapper.experimental.hangs.beforeSendHang = { event, _ in event }
        XCTAssertNotNil(options.experimental.hangs.beforeSendHang)
        XCTAssertNotNil(wrapper.experimental.hangs.beforeSendHang)

        // -- Act --
        wrapper.experimental.hangs.beforeSendHang = nil

        // -- Assert --
        XCTAssertNil(options.experimental.hangs.beforeSendHang)
        XCTAssertNil(wrapper.experimental.hangs.beforeSendHang)
    }
}
