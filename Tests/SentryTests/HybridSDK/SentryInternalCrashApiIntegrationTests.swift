#if SWIFT_PACKAGE
@_spi(Private) @testable import Sentry
#else
@testable import Sentry
#endif
import XCTest

final class SentryInternalCrashApiIntegrationTests: XCTestCase {

    override func tearDown() {
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = true
        SentrySDK.close()
        super.tearDown()
    }

    func testEnableUnhandledCPPExceptionReporting_whenDisabled_shouldKeepValueAfterClose() {
        // -- Arrange --
        XCTAssertTrue(SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting)

        // -- Act --
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = false
        SentrySDK.close()

        // -- Assert --
        XCTAssertFalse(SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting)
    }
}
