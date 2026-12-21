#if SWIFT_PACKAGE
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
        wrapper.experimental.hangs.enableV3 = true

        // -- Assert --
        XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.375)
        XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.0125)
        XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 2.5)
        XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 15)
        XCTAssertTrue(options.experimental.hangs.enableV3)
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

}
