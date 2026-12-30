#if SWIFT_PACKAGE
@_spi(Private) @testable import Sentry
#else
@testable import Sentry
#endif
import SentryTestUtils
import XCTest

final class SentryInternalStacktraceApiIntegrationTests: XCTestCase {

    override func tearDown() {
        SentrySDK.close()
        super.tearDown()
    }

    private func startSDK(configure: @escaping (Options) -> Void = { _ in }) {
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnForTestCase(type: SentryInternalStacktraceApiIntegrationTests.self)
            options.removeAllIntegrations()
            configure(options)
        }
    }

    func testFromReturnAddresses_shouldReturnFramesFromOldestToYoungest() throws {
        // -- Arrange --
        startSDK()
        let addresses = Thread.callStackReturnAddresses.map(\.uint64Value)

        // -- Act --
        let stacktrace = try XCTUnwrap(SentrySDK.internal.stacktrace.fromReturnAddresses(addresses))

        // -- Assert --
        XCTAssertEqual(
            stacktrace.frames.map(\.instructionAddress),
            addresses.reversed().map { String(format: "0x%016llx", $0) }
        )
        let youngest = try XCTUnwrap(stacktrace.frames.last)
        XCTAssertNotNil(youngest.package)
        XCTAssertNotNil(youngest.imageAddress)
    }

    func testFromReturnAddresses_whenImageInAppIncludes_shouldMarkFramesInApp() throws {
        // -- Arrange --
        let addresses = Thread.callStackReturnAddresses.map(\.uint64Value)
        func inAppFlagsOfCoreFoundationFrames() throws -> [Bool] {
            let frames = try XCTUnwrap(SentrySDK.internal.stacktrace.fromReturnAddresses(addresses)).frames
            return frames
                .filter { ($0.package as NSString?)?.lastPathComponent == "CoreFoundation" }
                .map { $0.inApp?.boolValue ?? false }
        }
        startSDK()
        let withoutInclude = try inAppFlagsOfCoreFoundationFrames()
        SentrySDK.close()

        // -- Act --
        startSDK { $0.add(inAppInclude: "CoreFoundation") }
        let withInclude = try inAppFlagsOfCoreFoundationFrames()

        // -- Assert --
        XCTAssertFalse(withoutInclude.isEmpty)
        XCTAssertFalse(withoutInclude.contains(true))
        XCTAssertEqual(withInclude.count, withoutInclude.count)
        XCTAssertFalse(withInclude.contains(false))
    }

    func testFromReturnAddresses_whenEmpty_shouldReturnNil() {
        // -- Arrange --
        startSDK()

        // -- Act & Assert --
        XCTAssertNil(SentrySDK.internal.stacktrace.fromReturnAddresses([]))
    }
}
