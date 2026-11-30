#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) import SentryTestUtils
import XCTest

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

class SentryInternalReplayApiTests: XCTestCase {

    private var sut: SentryInternalReplayApi!

    override func setUp() {
        super.setUp()
        let container = SentryDependencyContainer.sharedInstance()
        sut = SentryInternalReplayApi(dependencies: container)
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - capture

    func testControls_beforeStart_shouldNotCrash() {
        sut.start()
        sut.startBuffering()
        sut.pause()
        sut.resume()
        sut.pauseTouchTracking()
        sut.resumeTouchTracking()
        sut.flush()
        sut.stop()

        let commandExpectation = expectation(description: "Replay commands executed")
        DispatchQueue.main.async { commandExpectation.fulfill() }
        wait(for: [commandExpectation], timeout: 1)
    }

    // MARK: - configure

    func testConfigure_shouldApplyThroughMainQueueDispatch() {
        // -- Arrange --
        let replayIntegrationProvider = RecordingReplayIntegrationProvider()
        let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()
        let sut = SentryInternalReplayApi(
            dependencies: Dependencies(
                replayIntegrationProvider: replayIntegrationProvider,
                dispatchQueueWrapper: dispatchQueueWrapper
            )
        )

        // -- Act --
        sut.configure(breadcrumbConverter: nil, screenshotProvider: nil)

        // -- Assert --
        XCTAssertEqual(dispatchQueueWrapper.blockOnMainInvocations.count, 1)
        XCTAssertEqual(replayIntegrationProvider.lookupCount, 1)
    }

    func testConfigure_whenMainQueueBlockNotRun_shouldNotConfigureReplay() {
        // -- Arrange --
        let replayIntegrationProvider = RecordingReplayIntegrationProvider()
        let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()
        dispatchQueueWrapper.blockBeforeMainBlock = { false }
        let sut = SentryInternalReplayApi(
            dependencies: Dependencies(
                replayIntegrationProvider: replayIntegrationProvider,
                dispatchQueueWrapper: dispatchQueueWrapper
            )
        )

        // -- Act --
        sut.configure(breadcrumbConverter: nil, screenshotProvider: nil)

        // -- Assert --
        XCTAssertEqual(dispatchQueueWrapper.blockOnMainInvocations.count, 1)
        XCTAssertEqual(replayIntegrationProvider.lookupCount, 0)
    }

    func testCapture_beforeStart_shouldReturnFalse() {
        XCTAssertFalse(sut.capture())
    }

    // MARK: - replayId

    func testReplayId_beforeStart_shouldReturnNil() {
        XCTAssertNil(sut.replayId)
    }

    // MARK: - addIgnoreClasses

    func testAddIgnoreClasses_beforeStart_shouldNotCrash() {
        sut.addIgnoreClasses([UILabel.self])
    }

    // MARK: - addRedactClasses

    func testAddRedactClasses_beforeStart_shouldNotCrash() {
        sut.addRedactClasses([UILabel.self])
    }

    // MARK: - setIgnoreContainerClass

    func testSetIgnoreContainerClass_beforeStart_shouldNotCrash() {
        sut.setIgnoreContainerClass(UIView.self)
    }

    // MARK: - setRedactContainerClass

    func testSetRedactContainerClass_beforeStart_shouldNotCrash() {
        sut.setRedactContainerClass(UIView.self)
    }

    // MARK: - setTags

    func testSetTags_beforeStart_shouldNotCrash() {
        sut.setTags(["key": "value"])
    }

    // MARK: - registerTraceId

    func testRegisterTraceId_beforeStart_shouldNotCrash() {
        sut.registerTraceId(SentryId())
    }

    func testRegisterTraceId_withEmptyId_beforeStart_shouldNotCrash() {
        sut.registerTraceId(SentryId.empty)
    }
}

/// Counts the lookups of the replay integration.
private final class RecordingReplayIntegrationProvider: ReplayIntegrationProvider {
    private(set) var lookupCount = 0

    func getReplayIntegration() -> SentrySessionReplayIntegration? {
        lookupCount += 1
        return nil
    }
}

private struct Dependencies: SentryInternalReplayApi.Dependencies {
    let replayIntegrationProvider: ReplayIntegrationProvider
    let dispatchQueueWrapper: SentryDispatchQueueWrapper

    var hub: Hub { SentryDependencyContainer.sharedInstance().hub }
}

#endif
