@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

/// Verifies that stack traces captured through the SDK's entry points start at the code that called
/// the SDK. The SDK is linked statically into the test bundle, so the image path can't tell SDK
/// frames apart from the frames of the tests.
final class SentryCaptureBoundaryTests: XCTestCase {

    private var capturedEvents: [Event] = []
    private var options: Options!

    override func setUp() {
        super.setUp()
        capturedEvents = []

        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentryCaptureBoundaryTests")
        options.removeAllIntegrations()
        options.enableCrashHandler = false
        options.attachStacktrace = true
        options.tracesSampleRate = 1.0
        options.enableAutoPerformanceTracing = true
        options.enableFileIOTracing = true
        options.enableSwizzling = true
        // The manual tracing helpers call the swizzled methods. With both enabled, the swizzled
        // method creates a second span, whose stack trace starts at the SDK frame that called it.
        options.enableDataSwizzling = false
        options.enableFileManagerSwizzling = false
        options.beforeSend = { [weak self] event, _ in
            self?.capturedEvents.append(event)
            return nil
        }
        self.options = options
    }

    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - The tests start the SDK.
        clearTestState()
    }

    // MARK: - SentrySDK

    func testSentrySDKCaptureMessage_shouldNotIncludeSdkFrames() throws {
        SentrySDK.start(options: options)

        SentrySDK.capture(message: "message")
        SentrySDK.capture(message: "message", scope: Scope())
        SentrySDK.capture(message: "message") { _ in }
        SentrySDK.capture(message: "message", attachAllThreads: false)
        SentrySDK.capture(message: "message", attachAllThreads: false) { _ in }
        SentrySDK.capture(message: "message", hint: Hint())
        SentrySDK.capture(message: "message", scope: Scope(), hint: Hint())
        SentrySDK.capture(message: "message", hint: Hint()) { _ in }

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 8)
    }

    func testSentrySDKCaptureError_shouldNotIncludeSdkFrames() throws {
        SentrySDK.start(options: options)
        let error = NSError(domain: "SentryCaptureBoundaryTests", code: 1)

        SentrySDK.capture(error: error)
        SentrySDK.capture(error: error, scope: Scope())
        SentrySDK.capture(error: error) { _ in }
        SentrySDK.capture(error: error, attachAllThreads: false)
        SentrySDK.capture(error: error, attachAllThreads: false) { _ in }
        SentrySDK.capture(error: error, hint: Hint())
        SentrySDK.capture(error: error, scope: Scope(), hint: Hint())
        SentrySDK.capture(error: error, hint: Hint()) { _ in }

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 8)
    }

    func testSentrySDKCaptureException_shouldNotIncludeSdkFrames() throws {
        SentrySDK.start(options: options)
        let exception = NSException(name: .genericException, reason: "reason")

        SentrySDK.capture(exception: exception)
        SentrySDK.capture(exception: exception, scope: Scope())
        SentrySDK.capture(exception: exception) { _ in }
        SentrySDK.capture(exception: exception, attachAllThreads: false)
        SentrySDK.capture(exception: exception, attachAllThreads: false) { _ in }
        SentrySDK.capture(exception: exception, hint: Hint())
        SentrySDK.capture(exception: exception, scope: Scope(), hint: Hint())
        SentrySDK.capture(exception: exception, hint: Hint()) { _ in }

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 8)
    }

    func testSentrySDKCaptureEvent_shouldNotIncludeSdkFrames() throws {
        SentrySDK.start(options: options)

        SentrySDK.capture(event: Event(level: .error))
        SentrySDK.capture(event: Event(level: .error), scope: Scope())
        SentrySDK.capture(event: Event(level: .error)) { _ in }
        SentrySDK.capture(event: Event(level: .error), attachAllThreads: false)
        SentrySDK.capture(event: Event(level: .error), attachAllThreads: false) { _ in }
        SentrySDK.capture(event: Event(level: .error), hint: Hint())
        SentrySDK.capture(event: Event(level: .error), scope: Scope(), hint: Hint())
        SentrySDK.capture(event: Event(level: .error), hint: Hint()) { _ in }

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 8)
    }

    func testSentrySDKCaptureMessage_whenAttachingAllThreads_shouldNotIncludeSdkFramesInCurrentThread() throws {
        SentrySDK.start(options: options)

        SentrySDK.capture(message: "message", attachAllThreads: true)

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 1)
    }

    func testSentrySDKCaptureMessage_whenCalledFromScopeCallbackOfOtherCapture_shouldKeepCallbackFrames() throws {
        SentrySDK.start(options: options)

        SentrySDK.capture(message: "outer") { _ in
            SentrySDK.capture(message: "inner")
        }

        XCTAssertEqual(capturedEvents.count, 2)
        let innerFrames = try currentThreadFrames(of: XCTUnwrap(capturedEvents.first))
        let outerFrames = try currentThreadFrames(of: XCTUnwrap(capturedEvents.last))
        // The inner capture runs in the callback, beneath the SDK frames of the outer capture. Those
        // frames stay, because only the frames above the code that called the SDK last are removed.
        try assertYoungestFrameIsTest(innerFrames)
        try assertNoSdkFrames(outerFrames)
        XCTAssertGreaterThan(innerFrames.count, outerFrames.count)
    }

    // MARK: - SentryHub

    func testSentryHubCapture_shouldNotIncludeSdkFrames() throws {
        let hub = SentryHub(client: SentryClient(options: options), andScope: Scope())
        let error = NSError(domain: "SentryCaptureBoundaryTests", code: 1)
        let exception = NSException(name: .genericException, reason: "reason")

        hub.capture(event: Event(level: .error))
        hub.capture(event: Event(level: .error), scope: Scope())
        hub.capture(event: Event(level: .error), scope: Scope(), hint: Hint())
        hub.capture(error: error)
        hub.capture(error: error, scope: Scope())
        hub.capture(error: error, scope: Scope(), hint: Hint())
        hub.capture(exception: exception)
        hub.capture(exception: exception, scope: Scope())
        hub.capture(exception: exception, scope: Scope(), hint: Hint())
        hub.capture(message: "message")
        hub.capture(message: "message", scope: Scope())
        hub.capture(message: "message", scope: Scope(), hint: Hint())

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 12)
    }

    // MARK: - SentryClient

    func testSentryClientCapture_shouldNotIncludeSdkFrames() throws {
        let client = try XCTUnwrap(SentryClient(options: options))
        let error = NSError(domain: "SentryCaptureBoundaryTests", code: 1)
        let exception = NSException(name: .genericException, reason: "reason")

        client.capture(event: Event(level: .error))
        client.capture(event: Event(level: .error), scope: Scope())
        client.capture(error: error)
        client.capture(error: error, scope: Scope())
        client.capture(exception: exception)
        client.capture(exception: exception, scope: Scope())
        client.capture(message: "message")
        client.capture(message: "message", scope: Scope())

        try assertCapturedEventsHaveNoSdkFrames(expectedCount: 8)
    }

    // MARK: - File I/O spans

    func testDataWriteWithSentryTracing_shouldNotIncludeSdkFramesInSpan() throws {
        startSDKKeepingAllSpanFrames()
        let transaction = SentrySDK.startTransaction(name: "transaction", operation: "operation", bindToScope: true)
        let url = try temporaryFileURL()

        try Data("data".utf8).writeWithSentryTracing(to: url)

        try assertChildSpansHaveNoSdkFrames(of: transaction, expectedCount: 1)
    }

    func testDataInitWithSentryTracing_shouldNotIncludeSdkFramesInSpan() throws {
        startSDKKeepingAllSpanFrames()
        let url = try temporaryFileURL()
        try Data("data".utf8).write(to: url)
        let transaction = SentrySDK.startTransaction(name: "transaction", operation: "operation", bindToScope: true)

        _ = try Data(contentsOfWithSentryTracing: url)

        try assertChildSpansHaveNoSdkFrames(of: transaction, expectedCount: 1)
    }

    func testFileManagerWithSentryTracing_shouldNotIncludeSdkFramesInSpan() throws {
        startSDKKeepingAllSpanFrames()
        let url = try temporaryFileURL()
        let copyUrl = try temporaryFileURL()
        let movedUrl = try temporaryFileURL()
        let transaction = SentrySDK.startTransaction(name: "transaction", operation: "operation", bindToScope: true)
        let fileManager = FileManager.default

        XCTAssertTrue(fileManager.createFileWithSentryTracing(atPath: url.path, contents: Data("data".utf8)))
        try fileManager.copyItemWithSentryTracing(at: url, to: copyUrl)
        try fileManager.moveItemWithSentryTracing(at: copyUrl, to: movedUrl)
        try fileManager.removeItemWithSentryTracing(at: movedUrl)

        try assertChildSpansHaveNoSdkFrames(of: transaction, expectedCount: 4)
    }

    func testSwizzledNSDataWrite_shouldNotIncludeSdkFramesInSpan() throws {
        options.enableDataSwizzling = true
        startSDKKeepingAllSpanFrames()
        let transaction = SentrySDK.startTransaction(name: "transaction", operation: "operation", bindToScope: true)
        let url = try temporaryFileURL()

        XCTAssertTrue(NSData(data: Data("data".utf8)).write(toFile: url.path, atomically: false))

        try assertChildSpansHaveNoSdkFrames(of: transaction, expectedCount: 1)
    }

    // MARK: - Helpers

    /// File I/O spans only keep the frames of images in the directory of the process, which
    /// excludes the test bundle. Using the root directory keeps the frames of the tests.
    private func startSDKKeepingAllSpanFrames() {
        let processInfoWrapper = MockSentryProcessInfo()
        processInfoWrapper.overrides.processDirectoryPath = "/"
        let container = SentryDependencyContainer.sharedInstance()
        container.fileIOTracker = SentryFileIOTracker(threadInspector: container.threadInspector, processInfoWrapper: processInfoWrapper)
        SentrySDK.start(options: options)
    }

    private func temporaryFileURL() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("SentryCaptureBoundaryTests")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        return url
    }

    private func currentThreadFrames(of event: Event) throws -> [Frame] {
        let thread = try XCTUnwrap(event.threads?.first { $0.current?.boolValue == true })
        return try XCTUnwrap(thread.stacktrace?.frames)
    }

    private func childSpans(of transaction: Span) throws -> [SentrySpanInternal] {
        let tracer = try XCTUnwrap(transaction as? SentryTracer)
        return tracer.children
    }

    private func assertChildSpansHaveNoSdkFrames(of transaction: Span, expectedCount: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let spans = try childSpans(of: transaction)
        XCTAssertEqual(spans.count, expectedCount, file: file, line: line)
        for span in spans {
            try assertNoSdkFrames(XCTUnwrap(span.frames, file: file, line: line), file: file, line: line)
        }
    }

    private func assertCapturedEventsHaveNoSdkFrames(expectedCount: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(capturedEvents.count, expectedCount, file: file, line: line)
        for event in capturedEvents {
            try assertNoSdkFrames(currentThreadFrames(of: event), file: file, line: line)
            for exception in event.exceptions ?? [] {
                if let frames = exception.stacktrace?.frames {
                    try assertNoSdkFrames(frames, file: file, line: line)
                }
            }
        }
    }

    /// Frames are ordered from the oldest to the youngest, so the last one must be the test that
    /// called the SDK.
    private func assertYoungestFrameIsTest(_ frames: [Frame], file: StaticString = #filePath, line: UInt = #line) throws {
        let functions = frames.map { symbolName(of: $0) ?? "<unknown>" }
        let youngest = try XCTUnwrap(functions.last, file: file, line: line)
        XCTAssertTrue(
            isTestFunction(youngest),
            "Expected the youngest frame to be the test, but it is \(youngest) in \(functions)", file: file, line: line
        )
    }

    private func assertNoSdkFrames(_ frames: [Frame], file: StaticString = #filePath, line: UInt = #line) throws {
        try assertYoungestFrameIsTest(frames, file: file, line: line)
        let sdkFunctions = frames.compactMap(symbolName(of:)).filter(isSdkFunction)
        XCTAssertEqual(sdkFunctions, [], "Expected no SDK frames", file: file, line: line)
    }

    /// The SDK doesn't symbolicate frames on the device, so resolve the symbol from the address.
    private func symbolName(of frame: Frame) -> String? {
        guard let hexAddress = frame.instructionAddress?.replacingOccurrences(of: "0x", with: ""),
              let address = UInt(hexAddress, radix: 16), address > 0 else {
            return nil
        }
        var info = Dl_info()
        // The address is a return address, which can already belong to the next symbol.
        guard dladdr(UnsafeRawPointer(bitPattern: address - 1), &info) != 0, let name = info.dli_sname else {
            return nil
        }
        return String(cString: name)
    }

    private func isTestFunction(_ function: String) -> Bool {
        // The mangled name of every Swift symbol of the test module starts with the module name.
        function.hasPrefix("$s11SentryTests")
    }

    private func isSdkFunction(_ function: String) -> Bool {
        if isTestFunction(function) {
            return false
        }
        // Swift symbols of the Sentry module, Objective-C methods and blocks of SDK classes, and C
        // functions of the SDK.
        return function.hasPrefix("$s6Sentry") || function.contains("[Sentry") || function.hasPrefix("sentry")
    }
}
