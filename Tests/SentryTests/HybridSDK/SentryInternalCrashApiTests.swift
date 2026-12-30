#if SWIFT_PACKAGE
@_spi(Private) @testable import Sentry
#else
@testable import Sentry
#endif
import XCTest

// A C function pointer can't capture context, so the handler records into a global.
private var reportedExceptions: [NSException] = []

final class SentryInternalCrashApiTests: XCTestCase {

    private struct MockDependencies: SentryInternalCrashApi.Dependencies {
        var fatalExceptionHandler: (@convention(c) (NSException) -> Void)?
    }

    override func tearDown() {
        reportedExceptions = []
        super.tearDown()
    }

    func testReportFatalException_whenHandlerInstalled_shouldForwardExceptionAndReturnTrue() {
        // -- Arrange --
        let sut = SentryInternalCrashApi(dependencies: MockDependencies(fatalExceptionHandler: { reportedExceptions.append($0) }))
        let exception = NSException(name: .genericException, reason: "fatal", userInfo: nil)

        // -- Act --
        let result = sut.reportFatalException(exception)

        // -- Assert --
        XCTAssertTrue(result)
        XCTAssertEqual(reportedExceptions.count, 1)
        XCTAssertTrue(reportedExceptions.first === exception)
    }

    func testReportFatalException_whenNoHandler_shouldReturnFalse() {
        // -- Arrange --
        let sut = SentryInternalCrashApi(dependencies: MockDependencies(fatalExceptionHandler: nil))

        // -- Act & Assert --
        XCTAssertFalse(sut.reportFatalException(NSException(name: .genericException, reason: "fatal", userInfo: nil)))
    }
}
