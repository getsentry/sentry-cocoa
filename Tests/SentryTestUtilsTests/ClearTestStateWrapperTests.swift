#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

final class ClearTestStateWrapperTests: XCTestCase {

    override func tearDown() {
        // swiftlint:disable:next avoid_clear_test_state - These adapter tests mutate global SDK state.
        clearTestState()
        super.tearDown()
    }

    func testClearTestState_whenGlobalStateWasMutated_shouldResetRepresentativeState() {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: name)
        SentrySDKInternal.start(options: options)
        SentrySDKInternal.lastRunStatusCalled = true
        XCTAssertNotNil(SentrySDKInternal.currentHub().getClient())

        // -- Act --
        // swiftlint:disable:next avoid_clear_test_state - The cleanup helper is the behavior under test.
        clearTestState()

        // -- Assert --
        XCTAssertNil(SentrySDKInternal.currentHub().getClient())
        XCTAssertFalse(SentrySDKInternal.lastRunStatusCalled)
        XCTAssertEqual(SentrySDKInternal.startInvocations, 0)
    }
}
