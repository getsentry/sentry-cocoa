@_spi(Private) @testable import Sentry
import XCTest

class SentryHintTests: XCTestCase {

    func testInit_shouldHaveNilProperties() {
        // -- Arrange --
        let hint = Hint()

        // -- Assert --
        XCTAssertNil(hint.originalError)
        XCTAssertNil(hint.originalException)
        XCTAssertTrue(hint.attachments.isEmpty)
    }

    func testInitWithError_shouldSetOriginalError() {
        // -- Arrange --
        let error = NSError(domain: "test", code: 1)

        // -- Act --
        let hint = Hint(error: error)

        // -- Assert --
        let resultError = hint.originalError as NSError?
        XCTAssertEqual(resultError, error)
        XCTAssertNil(hint.originalException)
        XCTAssertTrue(hint.attachments.isEmpty)
    }

    func testInitWithException_shouldSetOriginalException() {
        // -- Arrange --
        let exception = NSException(name: .genericException, reason: "test")

        // -- Act --
        let hint = Hint(exception: exception)

        // -- Assert --
        XCTAssertNil(hint.originalError)
        XCTAssertEqual(hint.originalException, exception)
        XCTAssertTrue(hint.attachments.isEmpty)
    }

    func testSetAndGetHintValue() {
        // -- Arrange --
        let hint = Hint()

        // -- Act --
        hint.setHintValue("value", forKey: "key")

        // -- Assert --
        XCTAssertEqual(hint.hintValue(forKey: "key") as? String, "value")
    }

    func testHintValue_whenKeyNotSet_shouldReturnNil() {
        // -- Arrange --
        let hint = Hint()

        // -- Assert --
        XCTAssertNil(hint.hintValue(forKey: "missing"))
    }

    func testRemoveHintValue() {
        // -- Arrange --
        let hint = Hint()
        hint.setHintValue("value", forKey: "key")

        // -- Act --
        hint.removeHintValue(forKey: "key")

        // -- Assert --
        XCTAssertNil(hint.hintValue(forKey: "key"))
    }

    func testRemoveHintValue_whenKeyNotSet_shouldNotCrash() {
        // -- Arrange --
        let hint = Hint()

        // -- Act --
        hint.removeHintValue(forKey: "nonexistent")

        // -- Assert --
        XCTAssertNil(hint.hintValue(forKey: "nonexistent"))
    }

    func testSetHintValue_shouldOverwriteExistingValue() {
        // -- Arrange --
        let hint = Hint()
        hint.setHintValue("old", forKey: "key")

        // -- Act --
        hint.setHintValue("new", forKey: "key")

        // -- Assert --
        XCTAssertEqual(hint.hintValue(forKey: "key") as? String, "new")
    }

    func testAttachments_shouldBeSettable() {
        // -- Arrange --
        let hint = Hint()
        let attachment = Attachment(data: Data("test".utf8), filename: "test.txt")

        // -- Act --
        hint.attachments = [attachment]

        // -- Assert --
        XCTAssertEqual(hint.attachments.count, 1)
        XCTAssertEqual(hint.attachments.first?.filename, "test.txt")
    }

    func testOriginalError_shouldBeSettable() {
        // -- Arrange --
        let hint = Hint()
        let error = NSError(domain: "test", code: 42)

        // -- Act --
        hint.originalError = error

        // -- Assert --
        let resultError = hint.originalError as NSError?
        XCTAssertEqual(resultError, error)
    }

    func testOriginalException_shouldBeSettable() {
        // -- Arrange --
        let hint = Hint()
        let exception = NSException(name: .genericException, reason: "reason")

        // -- Act --
        hint.originalException = exception

        // -- Assert --
        XCTAssertEqual(hint.originalException, exception)
    }

    func testThreadSafety() {
        // -- Arrange --
        let hint = Hint()
        let iterations = 100
        let expectation = expectation(description: "concurrent access")
        expectation.expectedFulfillmentCount = iterations

        // -- Act --
        for i in 0..<iterations {
            DispatchQueue.global().async {
                hint.setHintValue(i, forKey: "key-\(i)")
                _ = hint.hintValue(forKey: "key-\(i)")
                hint.originalError = NSError(domain: "test", code: i)
                _ = hint.originalError
                hint.attachments = [Attachment(data: Data("test".utf8), filename: "f\(i).txt")]
                _ = hint.attachments
                expectation.fulfill()
            }
        }

        // -- Assert --
        wait(for: [expectation], timeout: 5)
    }

    // MARK: - Concurrency

    func testOriginalErrorAndException_whenAccessedConcurrently_shouldNotCrash() {
        // -- Arrange --
        let hint = Hint()

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: 1_000) { i in
            if i.isMultiple(of: 2) {
                hint.originalError = NSError(domain: "test", code: i)
                hint.originalException = NSException(name: .genericException, reason: "reason-\(i)")
            } else {
                _ = hint.originalError
                _ = hint.originalException
            }
        }

        // -- Assert --
        XCTAssertNotNil(hint.originalError)
        XCTAssertNotNil(hint.originalException)
    }

    func testAttachments_whenMutatedConcurrently_shouldNotCrashOrLoseWrites() {
        // -- Arrange --
        let hint = Hint()
        let iterations = 1_000

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: iterations) { i in
            if i.isMultiple(of: 2) {
                hint.attachments = [Attachment(data: Data("test".utf8), filename: "f\(i).txt")]
            } else {
                _ = hint.attachments.count
            }
        }

        // -- Assert --
        XCTAssertEqual(hint.attachments.count, 1)
    }

    func testHintValues_whenMutatedConcurrently_shouldKeepEveryKey() {
        // -- Arrange --
        let hint = Hint()
        let iterations = 1_000

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: iterations) { i in
            hint.setHintValue(i, forKey: "key-\(i)")
            _ = hint.hintValue(forKey: "key-\(i)")
        }

        // -- Assert --
        for i in 0..<iterations {
            XCTAssertEqual(hint.hintValue(forKey: "key-\(i)") as? Int, i)
        }
    }

    func testHintValues_whenSameKeyMutatedConcurrently_shouldNotCrash() {
        // -- Arrange --
        let hint = Hint()

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: 1_000) { i in
            switch i % 3 {
            case 0: hint.setHintValue(i, forKey: "key")
            case 1: _ = hint.hintValue(forKey: "key")
            default: hint.removeHintValue(forKey: "key")
            }
        }

        // -- Assert --
        // The final state depends on scheduling; the test verifies that concurrent
        // set/get/remove of the same key does not crash or corrupt the storage.
        hint.setHintValue("final", forKey: "key")
        XCTAssertEqual(hint.hintValue(forKey: "key") as? String, "final")
    }

    // MARK: - Values derived from the event

    func testDerivedValues_whenNotUpdated_shouldBeFalse() {
        // -- Arrange --
        let hint = Hint()

        // -- Act & Assert --
        XCTAssertFalse(hint.isUnhandledException)
#if os(iOS) || os(macOS) || os(visionOS)
        XCTAssertFalse(hint.isMetricKitEvent)
#endif
    }

    func testUpdate_whenNoExceptions_shouldNotBeUnhandledException() {
        // -- Arrange --
        let hint = Hint()

        // -- Act --
        hint.update(from: Event(level: .fatal))

        // -- Assert --
        XCTAssertFalse(hint.isUnhandledException)
    }

    func testUpdate_whenExceptionHasNoMechanism_shouldNotBeUnhandledException() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [Exception(value: "value", type: "type")]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertFalse(hint.isUnhandledException)
    }

    func testUpdate_whenMechanismHasNoHandledValue_shouldNotBeUnhandledException() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [exception(handled: nil)]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertFalse(hint.isUnhandledException)
    }

    func testUpdate_whenExceptionIsHandled_shouldNotBeUnhandledException() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [exception(handled: true)]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertFalse(hint.isUnhandledException)
    }

    func testUpdate_whenAnyExceptionIsUnhandled_shouldBeUnhandledException() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [exception(handled: true), exception(handled: false)]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertTrue(hint.isUnhandledException)
    }

    func testUpdate_whenEventChanges_shouldResetValues() {
        // -- Arrange --
        let crashEvent = Event()
        crashEvent.exceptions = [exception(handled: false, mechanismType: "MXCrashDiagnostic")]
        let hint = Hint()
        hint.update(from: crashEvent)

        // -- Act --
        hint.update(from: Event())

        // -- Assert --
        XCTAssertFalse(hint.isUnhandledException)
#if os(iOS) || os(macOS) || os(visionOS)
        XCTAssertFalse(hint.isMetricKitEvent)
#endif
    }

#if os(iOS) || os(macOS) || os(visionOS)
    func testUpdate_whenEventIsNotFromMetricKit_shouldNotBeMetricKitEvent() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [exception(handled: false)]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertFalse(hint.isMetricKitEvent)
    }

    func testUpdate_whenMetricKitHang_shouldBeHandledMetricKitEvent() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [exception(handled: true, mechanismType: "mx_hang_diagnostic")]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertTrue(hint.isMetricKitEvent)
        XCTAssertFalse(hint.isUnhandledException)
    }

    func testUpdate_whenMetricKitCrash_shouldBeUnhandledMetricKitEvent() {
        // -- Arrange --
        let event = Event()
        event.exceptions = [exception(handled: false, mechanismType: "MXCrashDiagnostic")]
        let hint = Hint()

        // -- Act --
        hint.update(from: event)

        // -- Assert --
        XCTAssertTrue(hint.isMetricKitEvent)
        XCTAssertTrue(hint.isUnhandledException)
    }
#endif // os(iOS) || os(macOS) || os(visionOS)

    private func exception(handled: Bool?, mechanismType: String = "mach") -> Exception {
        let exception = Exception(value: "value", type: "type")
        let mechanism = Mechanism(type: mechanismType)
        mechanism.handled = handled.map(NSNumber.init(value:))
        exception.mechanism = mechanism
        return exception
    }
}
