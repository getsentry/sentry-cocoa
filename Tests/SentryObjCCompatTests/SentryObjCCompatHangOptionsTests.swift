#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@testable import SentryObjCCompat
import XCTest

final class SentryObjCCompatHangOptionsTests: XCTestCase {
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

    func testHangs_whenNativeOptionsAreReplaced_shouldKeepExistingWrapperConnected() {
        // -- Arrange --
        let options = Options()
        let hangs = SentryObjCOptions(options).experimental.hangs
        var replacement = SentryHangOptions()
        replacement.reportingThreshold = .seconds(3)

        // -- Act --
        options.experimental.hangs = replacement
        hangs.profilingMaxDuration = .seconds(15)

        // -- Assert --
        XCTAssertEqual(hangs.reportingThreshold.timeInterval, 3)
        XCTAssertEqual(options.experimental.hangs.profilingMaxDuration, .seconds(15))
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
