@_spi(Private) @testable import Sentry
import _SentryPrivate
import SentryTestUtils
import XCTest

class SentryStacktraceBuilderTests: XCTestCase {
    
    private class Fixture {
        let queue = DispatchQueue(label: "SentryStacktraceBuilderTests")

        var sut: SentryStacktraceBuilder {
            SentryDependencyContainer.sharedInstance().reachability = TestSentryReachability()
            let res = SentryStacktraceBuilder(crashStackEntryMapper: SentryCrashStackEntryMapper(inAppLogic: SentryInAppLogic(inAppIncludes: [])))
            return res
        }
    }

    private var fixture: Fixture!
    
    override class func setUp() {
        super.setUp()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }

    override func setUp() {
        super.setUp()
        fixture = Fixture()
    }

    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    // MARK: - Capture boundary

    func testCaptureBoundary_whenMarked_shouldKeepFramesFromCallerOfMarkedFunction() throws {
        // -- Arrange --
        let sut = fixture.sut

        // -- Act --
        let unmarked = addresses(of: captureFromUnmarkedFunction(sut))
        let marked = addresses(of: captureFromMarkedFunction(sut))

        // -- Assert --
        // Frames are ordered oldest to youngest. Everything above this test method is shared, and the
        // youngest kept frame is this test method, at a different call site than the unmarked capture.
        let youngestIndex = try XCTUnwrap(marked.indices.last)
        XCTAssertEqual(Array(marked.dropLast()), Array(unmarked.prefix(youngestIndex)))
        XCTAssertNotEqual(marked[youngestIndex], unmarked[youngestIndex])
        XCTAssertGreaterThan(unmarked.count, marked.count + 2)
    }

    func testCaptureBoundary_whenMarkedFunctionReturned_shouldKeepAllFrames() {
        // -- Arrange --
        let sut = fixture.sut
        let reference = addresses(of: captureFromUnmarkedFunction(sut))

        // -- Act --
        markAndReturn()
        let actual = addresses(of: captureFromUnmarkedFunction(sut))

        // -- Assert --
        XCTAssertEqual(actual.count, reference.count)
    }

    func testCaptureBoundary_whenNested_shouldUseYoungestMarker() {
        // -- Arrange --
        let sut = fixture.sut

        // -- Act --
        let direct = addresses(of: captureFromMarkedFunction(sut))
        let nested = addresses(of: captureFromNestedMarkedFunctions(sut, depth: 1))

        // -- Assert --
        // The function with the outer marker stands in for non-SDK code that runs beneath an SDK
        // frame, such as a swizzled method calling the original. Its frame must be kept.
        XCTAssertEqual(nested.count, direct.count + 1)
    }

    func testCaptureBoundary_whenMoreNestedMarkersThanCapacity_shouldUseYoungestMarker() {
        // -- Arrange --
        let sut = fixture.sut

        // -- Act --
        let direct = addresses(of: captureFromMarkedFunction(sut))
        let nested = addresses(of: captureFromNestedMarkedFunctions(sut, depth: 8))

        // -- Assert --
        XCTAssertEqual(nested.count, direct.count + 8)
    }

    func testCaptureBoundaryIfNone_whenNoMarker_shouldKeepFramesFromCallerOfMarkedFunction() {
        // -- Arrange --
        let sut = fixture.sut

        // -- Act --
        let direct = addresses(of: captureFromMarkedFunction(sut))
        let fallback = addresses(of: captureFromFallbackMarkedFunction(sut))

        // -- Assert --
        XCTAssertEqual(fallback.count, direct.count)
        XCTAssertEqual(Array(fallback.dropLast()), Array(direct.dropLast()))
    }

    func testCaptureBoundaryIfNone_whenMarkerOnStack_shouldKeepExistingMarker() {
        // -- Arrange --
        let sut = fixture.sut

        // -- Act --
        let direct = addresses(of: captureFromMarkedFunction(sut))
        let fallbackBeneathMarker = addresses(of: captureFromMarkedFunctionCallingFallback(sut))

        // -- Assert --
        XCTAssertEqual(fallbackBeneathMarker.count, direct.count)
        XCTAssertEqual(Array(fallbackBeneathMarker.dropLast()), Array(direct.dropLast()))
    }

    func testCaptureBoundary_whenMarkedOnOtherThread_shouldKeepAllFrames() {
        // -- Arrange --
        let sut = fixture.sut
        let reference = addresses(of: captureFromUnmarkedFunction(sut))
        let markedOnOtherThread = expectation(description: "Marked on other thread")

        // -- Act --
        var returnAddressOnOtherThread: UInt = 0
        Thread.detachNewThread {
            returnAddressOnOtherThread = self.markAndReadReturnAddress()
            markedOnOtherThread.fulfill()
        }
        wait(for: [markedOnOtherThread], timeout: 10)
        let actual = addresses(of: captureFromUnmarkedFunction(sut))

        // -- Assert --
        XCTAssertNotEqual(returnAddressOnOtherThread, 0)
        XCTAssertEqual(actual.count, reference.count)
    }

    func testCaptureBoundaryReturnAddress_whenNoMarker_shouldReturnZero() {
        // -- Act --
        let returnAddress = sentry_capture_boundary_return_address()

        // -- Assert --
        XCTAssertEqual(returnAddress, 0)
    }

    func testEnoughFrames() {
        let actual = fixture.sut.buildStacktraceForCurrentThread()
        
        // The stacktrace has usually more than 40 frames. Feel free to change the number if the tests are failing
        XCTAssertGreaterThan(actual.frames.count, 30, "Not enough stacktrace frames. It should be more than 30, but was \(actual.frames.count)")
    }
    
    func testFramesAreFilled() {
        let actual = fixture.sut.buildStacktraceForCurrentThread()
        
        // We don't know the actual values of the frames so we can't write
        // deterministic tests here. Therefore we just make sure they are
        // filled with some values.
        for frame in actual.frames {
            XCTAssertNotNil(frame.imageAddress)
            XCTAssertNotNil(frame.instructionAddress)
        }
    }
    
    func testFramesOrder() throws {
        // -- Act --
        let actual = fixture.sut.buildStacktraceForCurrentThread()

        // -- Assert --
        // Make sure the first 4 frames contain an address close to the main function
        let firstFrameNames = actual.frames.prefix(4).compactMap { frame in
            let instructionAddress = frame.instructionAddress?.replacingOccurrences(of: "0x", with: "") ?? ""
            let instruction = Int(instructionAddress, radix: 16) ?? 0
            return name(for: instruction)
        }
        #if targetEnvironment(simulator)
        // Xcode 27 resolves the simulator entry point as main or dyld-internal instead of start_sim.
        let entryPointNames = ["start_sim", "main", "dyld-internal"]
        #else
        let entryPointNames = ["start", "main"]
        #endif
        XCTAssertTrue(
            firstFrameNames.contains(where: entryPointNames.contains),
            "Expected frames to be ordered from caller to callee (xctest's main expected in first few frames). Found: \(firstFrameNames)"
        )
    }

    func testConcurrentStacktraces() throws {
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnAsString(username: "SentryStacktraceBuilderTests")
            options.swiftAsyncStacktraces = true
            options.debug = true
            options.removeAllIntegrations()
            options.swiftAsyncStacktraces = true
            options.enableCrashHandler = false
        }

        let waitForAsyncToRun = expectation(description: "Wait async functions")
        Task {
            print("\(Date()) [Sentry] [TEST] running async task...")
            let filteredFrames = await self.firstFrame()
            waitForAsyncToRun.fulfill()
            XCTAssertGreaterThanOrEqual(filteredFrames, 3, "The Stacktrace must include the async callers.")
        }

        wait(for: [waitForAsyncToRun], timeout: 10)
    }

    func testConcurrentStacktraces_noStitching() throws {
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnAsString(username: "SentryStacktraceBuilderTests")
            options.swiftAsyncStacktraces = false
            options.debug = true
            options.removeAllIntegrations()
            options.swiftAsyncStacktraces = false
            options.enableCrashHandler = false
        }

        let waitForAsyncToRun = expectation(description: "Wait async functions")
        Task {
            print("\(Date()) [Sentry] [TEST] running async task...")
            let filteredFrames = await self.firstFrame()
            waitForAsyncToRun.fulfill()
            XCTAssertLessThan(filteredFrames, 3, "The stacktrace must not stitch all async callers.")
        }

        wait(for: [waitForAsyncToRun], timeout: 10)
    }

    func testClose_whenSwiftAsyncStitchingEnabled_shouldPreserveStitching() {
        // -- Arrange --
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnAsString(username: "SentryStacktraceBuilderTests")
            options.removeAllIntegrations()
            options.swiftAsyncStacktraces = true
            options.enableCrashHandler = false
        }

        // -- Act --
        SentrySDK.close()

        // -- Assert --
        let waitForAsyncToRun = expectation(description: "Wait for async stack capture")
        Task {
            let filteredFrames = await self.firstFrame()
            XCTAssertGreaterThanOrEqual(filteredFrames, 3, "SDK close must preserve KSCrash's process-lifetime configuration.")
            waitForAsyncToRun.fulfill()
        }
        wait(for: [waitForAsyncToRun], timeout: 10)
    }

    func testReinitialize_whenSwiftAsyncStitchingDisabled_shouldDisableStitching() {
        // -- Arrange --
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnAsString(username: "SentryStacktraceBuilderTests")
            options.removeAllIntegrations()
            options.swiftAsyncStacktraces = true
            options.enableCrashHandler = false
        }
        SentrySDK.close()

        // -- Act --
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnAsString(username: "SentryStacktraceBuilderTests")
            options.removeAllIntegrations()
            options.swiftAsyncStacktraces = false
            options.enableCrashHandler = false
        }

        // -- Assert --
        let waitForAsyncToRun = expectation(description: "Wait for async stack capture")
        Task {
            let filteredFrames = await self.firstFrame()
            XCTAssertLessThan(filteredFrames, 3, "SDK reinitialization must apply the latest Swift async option.")
            waitForAsyncToRun.fulfill()
        }
        wait(for: [waitForAsyncToRun], timeout: 10)
    }

    private func firstFrame() async -> Int {
        print("\(Date()) [Sentry] [TEST] first async frame about to await...")
        return await innerFrame1()
    }

    private func innerFrame1() async -> Int {
        print("\(Date()) [Sentry] [TEST] second async frame about to await on task...")
        await Task { @MainActor in
            print("\(Date()) [Sentry] [TEST] executing task inside second async frame...")
        }.value
        return await innerFrame2()
    }

    private func innerFrame2() async -> Int {
        let needed = ["firstFrame", "innerFrame1", "innerFrame2"]
        let actual = fixture.sut.buildStacktraceForCurrentThreadAsyncUnsafe()!
        let symbolNames = actual.frames
            .compactMap({ $0.instructionAddress?.replacingOccurrences(of: "0x", with: "") })
            .compactMap { Int($0, radix: 16) }
            .compactMap { addr in
                name(for: addr)
            }
        let filteredFrames = symbolNames
            .filter { needed.contains(where: $0.contains) }
        print("\(Date()) [Sentry] [TEST] returning filtered frames.")
        return filteredFrames.count
    }
    
    private func name(for addr: Int) -> String? {
        var sym = Dl_info()
        dladdr(UnsafeMutableRawPointer(bitPattern: addr), &sym)
        if let symName = sym.dli_sname {
            return String(cString: symName)
        }
        return nil
    }

    // MARK: - Capture boundary helpers

    private func addresses(of stacktrace: SentryStacktrace) -> [String] {
        stacktrace.frames.compactMap { $0.instructionAddress }
    }

    @inline(never)
    private func captureFromMarkedFunction(_ sut: SentryStacktraceBuilder) -> SentryStacktrace {
        sentry_mark_capture_boundary()
        return sut.buildStacktraceForCurrentThread()
    }

    @inline(never)
    private func captureFromNestedMarkedFunctions(_ sut: SentryStacktraceBuilder, depth: Int) -> SentryStacktrace {
        sentry_mark_capture_boundary()
        let result = depth > 1 ? captureFromNestedMarkedFunctions(sut, depth: depth - 1) : captureFromMarkedFunction(sut)
        // Keeps the call above from becoming a tail call, which would drop this frame.
        XCTAssertFalse(result.frames.isEmpty)
        return result
    }

    @inline(never)
    private func captureFromFallbackMarkedFunction(_ sut: SentryStacktraceBuilder) -> SentryStacktrace {
        sentry_mark_capture_boundary_if_none()
        return sut.buildStacktraceForCurrentThread()
    }

    @inline(never)
    private func captureFromMarkedFunctionCallingFallback(_ sut: SentryStacktraceBuilder) -> SentryStacktrace {
        sentry_mark_capture_boundary()
        let result = captureFromFallbackMarkedFunction(sut)
        XCTAssertFalse(result.frames.isEmpty)
        return result
    }

    @inline(never)
    private func markAndReadReturnAddress() -> UInt {
        sentry_mark_capture_boundary()
        return sentry_capture_boundary_return_address()
    }

    @inline(never)
    private func captureFromUnmarkedFunction(_ sut: SentryStacktraceBuilder) -> SentryStacktrace {
        sut.buildStacktraceForCurrentThread()
    }

    @inline(never)
    private func markAndReturn() {
        sentry_mark_capture_boundary()
    }
}
