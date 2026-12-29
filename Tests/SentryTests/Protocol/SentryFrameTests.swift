@_spi(Private) @testable import Sentry
import SentryTestUtils
import XCTest

class SentryFrameTests: XCTestCase {

    func testSerialize() {
        // Arrange
        let frame = TestData.mainFrame
        
        // Act
        let actual = frame.serialize()
        
        // Assert
        XCTAssertEqual(frame.symbolAddress, actual["symbol_addr"] as? String)
        XCTAssertEqual(frame.fileName, actual["filename"] as? String)
        XCTAssertEqual(frame.module, actual["module"] as? String)
        XCTAssertEqual(frame.lineNumber, actual["lineno"] as? NSNumber)
        XCTAssertEqual(frame.columnNumber, actual["colno"] as? NSNumber)
        XCTAssertEqual(frame.package, actual["package"] as? String)
        XCTAssertEqual(frame.imageAddress, actual["image_addr"] as? String)
        XCTAssertEqual(frame.instructionAddress, actual["instruction_addr"] as? String)
        XCTAssertEqual(frame.platform, actual["platform"] as? String)
        XCTAssertEqual(frame.contextLine, actual["context_line"] as? String)
        XCTAssertEqual(frame.preContext, actual["pre_context"] as? [String])
        XCTAssertEqual(frame.postContext, actual["post_context"] as? [String])
        XCTAssertEqual(frame.vars as? [String: AnyHashable], actual["vars"] as? [String: AnyHashable])
        XCTAssertEqual(frame.inApp, actual["in_app"] as? NSNumber)
        XCTAssertEqual(frame.stackStart, actual["stack_start"] as? NSNumber)
    }
    
    func testSerialize_WithGodotFrame() {
        // Arrange
        let frame = TestData.godotFrame
        
        // Act
        let actual = frame.serialize()
        
        // Assert
        XCTAssertEqual(frame.symbolAddress, actual["symbol_addr"] as? String)
        XCTAssertEqual(frame.fileName, actual["filename"] as? String)
        XCTAssertEqual(frame.module, actual["module"] as? String)
        XCTAssertEqual(frame.lineNumber, actual["lineno"] as? NSNumber)
        XCTAssertEqual(frame.columnNumber, actual["colno"] as? NSNumber)
        XCTAssertEqual(frame.package, actual["package"] as? String)
        XCTAssertEqual(frame.imageAddress, actual["image_addr"] as? String)
        XCTAssertEqual(frame.instructionAddress, actual["instruction_addr"] as? String)
        XCTAssertEqual(frame.platform, actual["platform"] as? String)
        XCTAssertEqual(frame.contextLine, actual["context_line"] as? String)
        XCTAssertEqual(frame.preContext, actual["pre_context"] as? [String])
        XCTAssertEqual(frame.postContext, actual["post_context"] as? [String])
        XCTAssertEqual(frame.vars as? [String: AnyHashable], actual["vars"] as? [String: AnyHashable])
        XCTAssertEqual(frame.inApp, actual["in_app"] as? NSNumber)
        XCTAssertEqual(frame.stackStart, actual["stack_start"] as? NSNumber)
    }
    
    func testDecode_WithAllProperties() throws {
        // Arrange
        let frame = TestData.mainFrame
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: frame.serialize()))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as FrameDecodable?)
        
        // Assert
        XCTAssertEqual(frame.symbolAddress, decoded.symbolAddress)
        XCTAssertEqual(frame.fileName, decoded.fileName)
        XCTAssertEqual(frame.module, decoded.module)
        XCTAssertEqual(frame.lineNumber, decoded.lineNumber)
        XCTAssertEqual(frame.columnNumber, decoded.columnNumber)
        XCTAssertEqual(frame.package, decoded.package)
        XCTAssertEqual(frame.imageAddress, decoded.imageAddress)
        XCTAssertEqual(frame.instructionAddress, decoded.instructionAddress)
        XCTAssertEqual(frame.platform, decoded.platform)
        XCTAssertEqual(frame.contextLine, decoded.contextLine)
        XCTAssertEqual(frame.preContext, decoded.preContext)
        XCTAssertEqual(frame.postContext, decoded.postContext)
        XCTAssertEqual(frame.vars as? [String: AnyHashable], decoded.vars as? [String: AnyHashable])
        XCTAssertEqual(frame.inApp, decoded.inApp)
        XCTAssertEqual(frame.stackStart, decoded.stackStart)
    }
    
    func testDecode_WithGodotFrame() throws {
        // Arrange
        let frame = TestData.godotFrame
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: frame.serialize()))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as FrameDecodable?)
        
        // Assert
        XCTAssertEqual(frame.symbolAddress, decoded.symbolAddress)
        XCTAssertEqual(frame.fileName, decoded.fileName)
        XCTAssertEqual(frame.module, decoded.module)
        XCTAssertEqual(frame.lineNumber, decoded.lineNumber)
        XCTAssertEqual(frame.columnNumber, decoded.columnNumber)
        XCTAssertEqual(frame.package, decoded.package)
        XCTAssertEqual(frame.imageAddress, decoded.imageAddress)
        XCTAssertEqual(frame.instructionAddress, decoded.instructionAddress)
        XCTAssertEqual(frame.platform, decoded.platform)
        XCTAssertEqual(frame.contextLine, decoded.contextLine)
        XCTAssertEqual(frame.preContext, decoded.preContext)
        XCTAssertEqual(frame.postContext, decoded.postContext)
        XCTAssertEqual(frame.vars as? [String: AnyHashable], decoded.vars as? [String: AnyHashable])
        XCTAssertEqual(frame.inApp, decoded.inApp)
        XCTAssertEqual(frame.stackStart, decoded.stackStart)
    }
    
    func testDecode_WithAllPropertiesNil() throws {
        // Arrange
        let frame = Frame()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: frame.serialize()))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as FrameDecodable?)
        
        // Assert
        XCTAssertNil(decoded.symbolAddress)
        XCTAssertNil(decoded.fileName)
        XCTAssertNil(decoded.module)
        XCTAssertNil(decoded.lineNumber)
        XCTAssertNil(decoded.columnNumber)
        XCTAssertNil(decoded.package)
        XCTAssertNil(decoded.imageAddress)
        XCTAssertNil(decoded.instructionAddress)
        XCTAssertNil(decoded.platform)
        XCTAssertNil(decoded.contextLine)
        XCTAssertNil(decoded.preContext)
        XCTAssertNil(decoded.postContext)
        XCTAssertNil(decoded.vars)
        XCTAssertNil(decoded.inApp)
        XCTAssertNil(decoded.stackStart)
    }
    
    func testSerialize_Bools() {
        // The shared helper requires SentryInternalSerializable. That conformance is an
        // Objective-C category, so this test checks the same boolean normalization directly.
        let frame = Frame()
        let inApp = NSNumber(value: 2)
        let stackStart = NSNumber(value: 2)
        frame.inApp = inApp
        frame.stackStart = stackStart

        let serialized = frame.serialize()

        let serializedInApp = serialized["in_app"] as? NSNumber
        XCTAssertEqual(true, serializedInApp?.boolValue)
        XCTAssertNotEqual(inApp, serializedInApp)

        let serializedStackStart = serialized["stack_start"] as? NSNumber
        XCTAssertEqual(true, serializedStackStart?.boolValue)
        XCTAssertNotEqual(stackStart, serializedStackStart)
    }
}
