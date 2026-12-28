#if SWIFT_PACKAGE
@testable import SentrySwift
#else
@testable import Sentry
#endif
import XCTest

final class SentryStorageDirectoryNameTests: XCTestCase {
    func testRawValue_whenNameIsHangs_shouldMatchPersistedDirectoryName() {
        // -- Act --
        let directoryName = SentryStorageDirectoryName.hangs.rawValue

        // -- Assert --
        XCTAssertEqual(directoryName, "hangs")
    }
}
