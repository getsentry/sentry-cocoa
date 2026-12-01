import SentryNativeUtils
import XCTest

final class SentryThreadSuspensionTests: XCTestCase {
    func testTryAcquire_whenAlreadyHeld_shouldFailUntilReleased() {
        // -- Arrange --
        let acquired = sentryThreadSuspensionTryAcquire()
        XCTAssertTrue(acquired)
        guard acquired else { return }

        // -- Act --
        let acquiredWhileHeld = sentryThreadSuspensionTryAcquire()
        sentryThreadSuspensionRelease()
        let reacquired = sentryThreadSuspensionTryAcquire()
        if reacquired {
            sentryThreadSuspensionRelease()
        }

        // -- Assert --
        XCTAssertFalse(acquiredWhileHeld)
        XCTAssertTrue(reacquired)
    }
}
