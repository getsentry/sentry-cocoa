import Foundation

#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif

@testable import SentryObjCCompat
import XCTest

final class SentryObjCCompatOptionsTests: XCTestCase {

    func testEnableScopePersistence_whenSetThroughObjCOptions_shouldUpdateSDKOptions() {
        // -- Arrange --
        let options = SentryObjCOptions()
        XCTAssertFalse(options.enableScopePersistence)

        // -- Act --
        options.enableScopePersistence = false

        // -- Assert --
        XCTAssertFalse(options.wrapped.enableScopePersistence)

        // -- Act --
        options.enableScopePersistence = true

        // -- Assert --
        XCTAssertTrue(options.wrapped.enableScopePersistence)
    }

    func testHangReportingMode_whenSetThroughObjCOptions_shouldUpdateSDKOptions() {
        // -- Arrange --
        let options = SentryObjCOptions()

        // -- Act --
        options.experimental.metrickit.hangReportingMode = .flamegraphAttachment

        // -- Assert --
        XCTAssertEqual(options.wrapped.experimental.metrickit.hangReportingMode, .flamegraphAttachment)

        // -- Act --
        options.experimental.metrickit.hangReportingMode = .legacy

        // -- Assert --
        XCTAssertEqual(options.wrapped.experimental.metrickit.hangReportingMode, .legacy)
    }

    override func tearDown() {
        SentryObjCSDK.close()
        super.tearDown()
    }

}
