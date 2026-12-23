#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import Darwin
import SentryTestUtils
import XCTest

class SentryDefaultThreadInspectorTests: XCTestCase {
    
    private class Fixture {
        var testMachineContextWrapper = TestMachineContextWrapper()
        var stacktraceBuilder = TestSentryStacktraceBuilder(crashStackEntryMapper: SentryCrashStackEntryMapper(inAppLogic: SentryInAppLogic(inAppIncludes: [])))
        var keepThreadAlive = true
        
        func getSut(testWithRealMachineContextWrapper: Bool = false) -> SentryDefaultThreadInspector {
            
            let machineContextWrapper = testWithRealMachineContextWrapper ? SentryCrashDefaultMachineContextWrapper() : testMachineContextWrapper as SentryCrashMachineContextWrapper
            let stacktraceBuilder = testWithRealMachineContextWrapper ? SentryStacktraceBuilder(crashStackEntryMapper: SentryCrashStackEntryMapper(inAppLogic: SentryInAppLogic(inAppIncludes: []))) : self.stacktraceBuilder

            return SentryDefaultThreadInspector(
                stacktraceBuilder: stacktraceBuilder,
                andMachineContextWrapper: machineContextWrapper
            )
        }
    }
    
    private var fixture: Fixture!
    
    override  func setUp() {
        super.setUp()
        fixture = Fixture()
    }

    override class func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    func testNoThreads() {
        let actual = fixture.getSut().getCurrentThreads()
        XCTAssertEqual(0, actual.count)
    }
    
    func testStacktraceHasFrames() throws {
        let actual = fixture.getSut(testWithRealMachineContextWrapper: true).getCurrentThreads()
        let stacktrace = try XCTUnwrap(actual.first).stacktrace
        
        // The stacktrace has usually more than 30 frames. Feel free to change the number if the tests are failing
        XCTAssertGreaterThan(stacktrace?.frames.count ?? 0, 30, "Not enough stacktrace frames. It should be more than 30, but was \(stacktrace?.frames.count ?? 0)")
    }
    
    func testCaptureThreads_whenSuspensionIsBusy_shouldSkipWithoutReleasingAdmission() {
        // -- Arrange --
        guard sentryThreadSuspensionTryAcquire() else {
            return XCTFail("Expected to acquire suspension admission")
        }
        defer { sentryThreadSuspensionRelease() }

        // -- Act --
        let buffer = sentryDefaultThreadInspectorCaptureThreads(false)
        defer { sentryDefaultThreadInspectorFreeThreadInfoBuffer(buffer) }

        // -- Assert --
        XCTAssertNil(buffer)
        XCTAssertFalse(sentryThreadSuspensionTryAcquire())
    }

    func testCaptureThreads_whenCaptureReturns_shouldReleaseAdmissionBeforeBufferIsFreed() throws {
        // -- Arrange --
        let buffer = try XCTUnwrap(sentryDefaultThreadInspectorCaptureThreads(false))
        defer { sentryDefaultThreadInspectorFreeThreadInfoBuffer(buffer) }

        // -- Act --
        let acquired = sentryThreadSuspensionTryAcquire()
        if acquired { sentryThreadSuspensionRelease() }

        // -- Assert --
        XCTAssertTrue(acquired)
    }

    func testGetCurrentThreadsWithStackTrace_whenStableIDsRequested_shouldKeepTheCurrentThreadIDAcrossCaptures() throws {
        // -- Arrange --
        let sut = fixture.getSut(testWithRealMachineContextWrapper: true)
        var expectedID: UInt64 = 0
        XCTAssertEqual(pthread_threadid_np(nil, &expectedID), 0)

        // -- Act --
        let first = sut.getCurrentThreadsWithStackTrace(usingStableIDs: true)
        let second = sut.getCurrentThreadsWithStackTrace(usingStableIDs: true)

        // -- Assert --
        try XCTSkipIf(first.isEmpty || second.isEmpty, "Thread capture is unavailable when the runner exceeds the inspector's thread limit")
        let firstID = try XCTUnwrap(first.first(where: { $0.current?.boolValue == true })?.threadId)
        let secondID = try XCTUnwrap(second.first(where: { $0.current?.boolValue == true })?.threadId)
        XCTAssertEqual(firstID.uint64Value, expectedID)
        XCTAssertEqual(secondID.uint64Value, expectedID)
    }

    func testGetCurrentThreadsWithStacktrace() {
        let queue = DispatchQueue(label: "test-queue", attributes: [.concurrent, .initiallyInactive])
        
        let expect = expectation(description: "Read every thread")
        expect.expectedFulfillmentCount = 10
        
        let sut = self.fixture.getSut(testWithRealMachineContextWrapper: true)

        for _ in 0..<10 {
            
            queue.async {
                let threads = sut.getCurrentThreadsWithStackTrace()

                if threads.count == 0 {
                    // If there are more than 70 threads getCurrentThreadsWithStackTrace
                    // returns an empty list because it can't handle so many threads.
                    // This is a known limitation SentryThreadInspector and should be
                    // addressed in https://github.com/getsentry/sentry-cocoa/issues/2825.
                    // We see this sometimes happening in CI.
                    expect.fulfill()
                    return
                }

                var threadsWithStackTraceFrames = 0

                for thread in threads {

                    guard let frames = thread.stacktrace?.frames else {
                        continue
                    }

                    if frames.count == 0 {
                        continue
                    }

                    for frame in frames {
                        XCTAssertNotNil(frame.instructionAddress)
                        XCTAssertNotNil(frame.imageAddress)
                        XCTAssertNil(frame.symbolAddress)
                    }

                    threadsWithStackTraceFrames += 1
                }

                let percantageWithStacktraceFrames = Double(threadsWithStackTraceFrames) / Double(threads.count)

                // During testing we usually have around 90% to 100%
                // We choose a bit lower threshold to avoid flaky tests in CI
                // Especially during the test when launching multiple threads for the concurrent DispatchQueue
                // it can occur that more than one thread have no stacktrace frames yet, because they just started.
                XCTAssertGreaterThan(percantageWithStacktraceFrames, 0.6, "More than 60% of threads should have stacktrace frames, but got \(percantageWithStacktraceFrames * 100)%")

                expect.fulfill()
            }
        }

        queue.activate()
        wait(for: [expect], timeout: 10)
    }

    func testGetCurrentThreadsWithStackTrace_whenMainThreadIsNotFirst_shouldLabelItCorrectly() throws {
        // -- Arrange --
        var captureOrder: [SentryCrashThread] = []
        fixture.testMachineContextWrapper.isMainThreadOverride = { thread in
            // Use a real capture without relying on the kernel to enumerate the main thread second.
            if captureOrder.count < 2, !captureOrder.contains(thread) {
                captureOrder.append(thread)
            }
            return captureOrder.element(at: 1) == thread
        }
        let sut = fixture.getSut()

        // -- Act --
        let threads = sut.getCurrentThreadsWithStackTrace()

        // -- Assert --
        try XCTSkipIf(threads.count < 2, "Thread capture is unavailable when the runner exceeds the inspector's thread limit")
        let first = try XCTUnwrap(threads.first)
        XCTAssertEqual(first.threadId, NSNumber(value: 1))
        XCTAssertEqual(first.isMain, NSNumber(value: true))
        XCTAssertFalse(threads.dropFirst().contains { $0.isMain?.boolValue == true })
    }

    func testGetCurrentThreadWithStackTrack_TooManyThreads() {
        let expect = expectation(description: "Wait all Threads")
        expect.expectedFulfillmentCount = 70

        let sut = self.fixture.getSut(testWithRealMachineContextWrapper: true)

        let lock = NSLock()
        for _ in 0..<expect.expectedFulfillmentCount {
            Thread.detachNewThread {
                expect.fulfill()
                lock.lock()
                var keepThreadAlive = self.fixture.keepThreadAlive
                lock.unlock()
                while keepThreadAlive {
                    Thread.sleep(forTimeInterval: 0.001)
                    lock.lock()
                    keepThreadAlive = self.fixture.keepThreadAlive
                    lock.unlock()
                }
            }
        }

        wait(for: [expect], timeout: 5)
        let suspendedThreads = sut.getCurrentThreadsWithStackTrace()
        lock.lock()
        fixture.keepThreadAlive = false
        lock.unlock()
        XCTAssertEqual(suspendedThreads.count, 0)
    }

    func testStackTrackForCurrentThreadAsyncUnsafe() throws {
        let stacktrace = try XCTUnwrap(fixture.getSut(testWithRealMachineContextWrapper: true).stacktraceForCurrentThreadAsyncUnsafe())

         let frames = try XCTUnwrap(stacktrace.frames)

        for frame in frames {
            XCTAssertNotNil(frame.instructionAddress)
            XCTAssertNotNil(frame.imageAddress)
            XCTAssertNil(frame.symbolAddress)
        }
    }

    func testOnlyCurrentThreadHasStacktrace() throws {
        let actual = fixture.getSut(testWithRealMachineContextWrapper: true).getCurrentThreads()
        XCTAssertEqual(true, try XCTUnwrap(actual.first).current)
        XCTAssertNotNil(try XCTUnwrap(actual.first).stacktrace)
        
        XCTAssertEqual(false, try XCTUnwrap(actual.element(at: 1)).current)
        XCTAssertNil(try XCTUnwrap(actual.element(at: 1)).stacktrace)
    }
    
    func testOnlyFirstThreadIsCurrent() throws {
        let actual = fixture.getSut(testWithRealMachineContextWrapper: true).getCurrentThreads()
        
        let thread0 = try XCTUnwrap(actual.first)
        XCTAssertEqual(true, thread0.current)
        
        let threadCount = actual.count
        for i in 1..<threadCount {
            XCTAssertEqual(false, actual[i].current)
        }
    }
    
    func testStacktraceOnlyForCurrentThread() throws {
        let actual = fixture.getSut(testWithRealMachineContextWrapper: true).getCurrentThreads()
        
        XCTAssertNotNil(try XCTUnwrap(actual.first).stacktrace)
        
        let threadCount = actual.count
        for i in 1..<threadCount {
            let thread = actual[i]
            XCTAssertNil(thread.stacktrace)
        }
    }
    
    func testCrashedIsFalseForAllThreads() {
        let actual = fixture.getSut(testWithRealMachineContextWrapper: true).getCurrentThreads()
        
        let threadCount = actual.count
        for i in 0..<threadCount {
            XCTAssertEqual(false, actual[i].crashed)
        }
    }
    
    func testThreadName() {
        let threadName = "thread.name123"
        fixture.testMachineContextWrapper.threadCount = 1
        fixture.testMachineContextWrapper.threadName = threadName
        
        let actual = fixture.getSut().getCurrentThreads()
        
        XCTAssertEqual(threadName, try XCTUnwrap(actual.first).name)
    }
    
    func testGetThreadName_EmptyThreadName() throws {
        fixture.testMachineContextWrapper.threadName = ""
        fixture.testMachineContextWrapper.threadCount = 1
        
        let actual = fixture.getSut().getCurrentThreads()
        XCTAssertEqual(1, actual.count)
        
        let thread = try XCTUnwrap(actual.first)
        XCTAssertNil(thread.name)
    }
    
    func testGetThreadNameFails() throws {
        fixture.testMachineContextWrapper.threadName = ""
        fixture.testMachineContextWrapper.getThreadNameSucceeds = false
        fixture.testMachineContextWrapper.threadCount = 1
        
        let actual = fixture.getSut().getCurrentThreads()
        XCTAssertEqual(1, actual.count)
        
        let thread = try XCTUnwrap(actual.first)
        XCTAssertNil(thread.name)
    }
    
    func testLongThreadName() throws {
        let threadName = String(repeating: "1", count: 127)
        fixture.testMachineContextWrapper.threadName = threadName
        fixture.testMachineContextWrapper.threadCount = 1
        
        let actual = fixture.getSut().getCurrentThreads()
        XCTAssertEqual(1, actual.count)
        
        let thread = try XCTUnwrap(actual.first)
        XCTAssertEqual(threadName, thread.name)
    }
    
    func testMainThreadAsFirstThread() {
        fixture.testMachineContextWrapper.mockThreads = [ ThreadInfo(threadId: 2, name: "Second Thread"), ThreadInfo(threadId: 1, name: "main") ]
        fixture.testMachineContextWrapper.mainThread = 1
        fixture.testMachineContextWrapper.threadCount = 2
         
        let sut = fixture.getSut()
        let threads = sut.getCurrentThreads()
        
        XCTAssertEqual(try XCTUnwrap(threads.first).name, "main")
        XCTAssertEqual(try XCTUnwrap(threads.element(at: 1)).name, "Second Thread")
    }

    func testOnlyOneThreadIsMain() {
        fixture.testMachineContextWrapper.mockThreads = [
            ThreadInfo(threadId: 2, name: "Main Thread"),
            ThreadInfo(threadId: 1, name: "First Thread") ]
        fixture.testMachineContextWrapper.mainThread = 2
        fixture.testMachineContextWrapper.threadCount = 2

        let actualThreads = fixture.getSut().getCurrentThreads()

        var actualMainThreadsCount = 0
        var mainThread: SentryThread?
        let threadCount = actualThreads.count
        for i in 0..<threadCount {
            if actualThreads[i].isMain!.boolValue {
                actualMainThreadsCount += 1
                mainThread = actualThreads[i]
            }
        }
        XCTAssertEqual(actualMainThreadsCount, 1)
        XCTAssertEqual(mainThread?.name, "Main Thread")
    }
}

private class TestSentryStacktraceBuilder: SentryStacktraceBuilder {
    
    var stackTraces = [SentryCrashThread: SentryStacktrace]()

    override func buildStacktrace(forThread thread: SentryCrashThread, context: UnsafeMutablePointer<SentryCrashMachineContext>) -> SentryStacktrace {
        return stackTraces[thread] ?? SentryStacktrace(frames: [], registers: [:])
    }
}

private struct ThreadInfo {
    var threadId: SentryCrashThread
    var name: String
}

private class TestMachineContextWrapper: NSObject, SentryCrashMachineContextWrapper {
        
    func fillContext(forCurrentThread context: UnsafeMutablePointer<SentryCrashMachineContext>) {
        // Do nothing
    }
    
    var threadCount: Int32 = 0
    func getThreadCount(_ context: UnsafeMutablePointer<SentryCrashMachineContext>) -> Int32 {
        threadCount
    }
    
    var mockThreads: [ThreadInfo]?
    func getThread(_ context: UnsafeMutablePointer<SentryCrashMachineContext>, with index: Int32) -> SentryCrashThread {
        mockThreads?[Int(index)].threadId ?? 0
    }
    
    var threadName: String = ""
    var getThreadNameSucceeds = true
    func getThreadName(_ thread: SentryCrashThread, andBuffer buffer: UnsafeMutablePointer<Int8>, andBufLength bufLength: Int32) -> Bool {
        if let mocks = mockThreads, let index = mocks.firstIndex(where: { $0.threadId == thread }) {
            strcpy(buffer, mocks[index].name)
            return true
        }
        
        if getThreadNameSucceeds {
            strcpy(buffer, threadName)
            return true
        } else {
            _ = Array(repeating: 0, count: Int(bufLength)).withUnsafeBufferPointer { bufferPointer in
                strcpy(buffer, bufferPointer.baseAddress)
            }
            return false
        }
    }
    
    var mainThread: SentryCrashThread?
    var isMainThreadOverride: ((SentryCrashThread) -> Bool)?
    func isMainThread(_ thread: SentryCrashThread) -> Bool {
        isMainThreadOverride?(thread) ?? (thread == mainThread)
    }
}
