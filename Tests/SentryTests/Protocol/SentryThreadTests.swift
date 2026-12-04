@_spi(Private) @testable import Sentry
import SentryTestUtils
import XCTest

class SentryThreadTests: XCTestCase {

    func testSerialize() {
        let thread = TestData.thread
        
        let actual = thread.serialize()
        
        // Changing the original doesn't modify the serialized
        thread.stacktrace = nil
        
        XCTAssertEqual(TestData.thread.threadId, try XCTUnwrap(actual["id"] as? NSNumber))
        XCTAssertFalse(try XCTUnwrap(actual["crashed"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(actual["current"] as? Bool))
        XCTAssertEqual(TestData.thread.name, try XCTUnwrap(actual["name"] as? String))
        XCTAssertNotNil(actual["stacktrace"])
        XCTAssertTrue(try XCTUnwrap(actual["main"] as? Bool))
    }
    
    func testSerialize_ThreadNameNil() {
        let thread = TestData.thread
        thread.name = nil
        
        let actual = thread.serialize()
        
        XCTAssertNil(actual["name"])
    }
    
    func testSerialize_whenNumberIsTwo_shouldEmitTrue() throws {
        // -- Arrange --
        let thread = SentryThread(threadId: 0)
        let raw = NSNumber(value: 2)

        // -- Act --
        thread.crashed = raw
        thread.current = raw
        thread.isMain = raw
        let serialized = thread.serialize()

        // -- Assert --
        for key in ["crashed", "current", "main"] {
            XCTAssertEqual(serialized[key] as? Bool, true, key)
            XCTAssertNotEqual(try XCTUnwrap(serialized[key] as? NSNumber), raw, key)
        }
    }

    func testSerialize_whenBooleanIsFalse_shouldKeepFalse() {
        // -- Arrange --
        let thread = SentryThread(threadId: 0)

        // -- Act --
        thread.crashed = false
        thread.current = false
        thread.isMain = false
        let serialized = thread.serialize()

        // -- Assert --
        XCTAssertEqual(serialized["crashed"] as? Bool, false)
        XCTAssertEqual(serialized["current"] as? Bool, false)
        XCTAssertEqual(serialized["main"] as? Bool, false)
    }

    func testSerialize_whenBooleanIsNil_shouldOmitFlag() {
        // -- Arrange --
        let thread = SentryThread(threadId: 1)

        // -- Act --
        let serialized = thread.serialize()

        // -- Assert --
        XCTAssertNil(serialized["crashed"])
        XCTAssertNil(serialized["current"])
        XCTAssertNil(serialized["main"])
        XCTAssertNil(serialized["name"])
        XCTAssertNil(serialized["stacktrace"])
    }

    func testInit_whenThreadIdIsNil_shouldSerializeFallback() {
        // -- Arrange --
        let thread = SentryThread(threadId: nil)

        // -- Act --
        let serialized = thread.serialize()

        // -- Assert --
        XCTAssertNil(thread.threadId)
        XCTAssertEqual(serialized["id"] as? NSNumber, NSNumber(value: 99))
    }

    func testSerialize_whenThreadIdIsZero_shouldKeepZero() {
        // -- Arrange --
        let thread = SentryThread(threadId: 0)

        // -- Act --
        let serialized = thread.serialize()

        // -- Assert --
        XCTAssertEqual(serialized["id"] as? NSNumber, NSNumber(value: 0))
    }

    func testStacktrace_whenAssigned_shouldKeepInstance() {
        // -- Arrange --
        let thread = SentryThread(threadId: 1)
        let stacktrace = SentryStacktrace(frames: [], registers: [:])

        // -- Act --
        thread.stacktrace = stacktrace

        // -- Assert --
        XCTAssertTrue(thread.stacktrace === stacktrace)
    }

    func testName_whenSourceMutates_shouldKeepCopy() {
        // -- Arrange --
        let thread = SentryThread(threadId: 1)
        let mutableName = NSMutableString(string: "worker")

        // -- Act --
        thread.name = mutableName as String
        mutableName.append(" mutated")

        // -- Assert --
        XCTAssertEqual(thread.name, "worker")
    }

    func testInit_whenOverridden_shouldCallThreadIdSetter() {
        // -- Arrange --
        let threadId = NSNumber(value: 4)

        // -- Act --
        let thread = ThreadIdRecordingThread(threadId: threadId)

        // -- Assert --
        XCTAssertEqual(thread.assignedThreadId, threadId)
        XCTAssertEqual(thread.threadId, threadId)
    }

    func testSerialize_whenStacktraceIsEmpty_shouldIncludeIt() {
        // -- Arrange --
        let thread = SentryThread(threadId: 1)
        thread.stacktrace = SentryStacktrace(frames: [], registers: [:])

        // -- Act --
        let serialized = thread.serialize()

        // -- Assert --
        let stacktrace = serialized["stacktrace"] as? [String: Any]
        XCTAssertEqual(stacktrace?.isEmpty, true)
    }
    
    func testDecode_WithAllProperties() throws {
        // Arrange
        let thread = TestData.thread
        let actual = thread.serialize()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as SentryThreadDecodable?)
        
        // Assert
        XCTAssertEqual(thread.threadId, decoded.threadId)
        XCTAssertEqual(thread.name, decoded.name)
        XCTAssertEqual(thread.crashed, decoded.crashed)
        XCTAssertEqual(thread.current, decoded.current)
        XCTAssertEqual(thread.isMain, decoded.isMain)
        
        let decodedStacktrace = try XCTUnwrap(decoded.stacktrace)
        let threadStacktrace = try XCTUnwrap(thread.stacktrace)
        XCTAssertEqual(threadStacktrace.frames.count, decodedStacktrace.frames.count)
        XCTAssertEqual(threadStacktrace.registers, decodedStacktrace.registers)
        XCTAssertEqual(threadStacktrace.snapshot, decodedStacktrace.snapshot)
    }

    func testDecode_WithAllPropertiesNil() throws {
        // Arrange
        let thread = SentryThread(threadId: 0)
        let actual = thread.serialize()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as SentryThreadDecodable?)
        
        // Assert
        XCTAssertEqual(thread.threadId, decoded.threadId)
        XCTAssertNil(decoded.name)
        XCTAssertNil(decoded.stacktrace)
        XCTAssertNil(decoded.crashed)
        XCTAssertNil(decoded.current)
        XCTAssertNil(decoded.isMain)
    }

    func testDecode_WithWrongThreadId_ReturnsNil() throws {
        // Arrange
        let thread = SentryThread(threadId: 10)
        var actual = thread.serialize()
        actual["id"] = "nil"
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act & Assert
        XCTAssertNil(decodeFromJSONData(jsonData: data) as SentryThreadDecodable?)
    }
    
}

private final class ThreadIdRecordingThread: SentryThread {
    var assignedThreadId: NSNumber?

    override var threadId: NSNumber? {
        get { super.threadId }
        set {
            assignedThreadId = newValue
            super.threadId = newValue
        }
    }
}
