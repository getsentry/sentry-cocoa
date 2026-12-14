@_spi(Private) @testable import Sentry
import XCTest

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

class SwiftDescriptorTests: XCTestCase {

    private class InnerClass: NSObject {
        
    }

    private class GenericClass<T>: NSObject {

    }
    
    func testDescriptionWithBaseObject() {
        let object = NSObject()
        let name = sanitize(object)
        
        XCTAssertEqual(name, "NSObject")
    }
    
    func testDescriptionWithSentryObject() {
        let object = Options()
        let name = sanitize(object)
        
        XCTAssertEqual(name, "Options")
    }
    
    func testDescriptionWithPrivateSwiftClass() {
        let object = InnerClass()
        let name = sanitize(object)
        
        XCTAssertNotEqual(name, object.description)
        XCTAssertEqual(name, "InnerClass")
    }

    func testGetObjectClassName_whenGenericClass_shouldMatchStringDescribing() {
        // -- Arrange --
        let object = GenericClass<GenericClass<[Int]>>()

        // -- Act --
        let name = SwiftDescriptor.getObjectClassName(object)

        // -- Assert --
        XCTAssertEqual(name, "GenericClass<GenericClass<Array<Int>>>")
        XCTAssertEqual(name, String(describing: type(of: object)))
    }
    
    func testGetSwiftErrorDescription_EnumValue() {
        let actual = SwiftDescriptor.getSwiftErrorDescription(LoginError.wrongPassword)
        XCTAssertEqual("wrongPassword", actual)
    }
    
    func testGetSwiftErrorDescription_EnumValueWithData() {
        let actual = SwiftDescriptor.getSwiftErrorDescription(LoginError.wrongUser(name: "Max"))
        XCTAssertEqual("wrongUser(name: \"Max\")", actual)
    }
    
    func testGetSwiftErrorDescription_StructWithData() {
        let actual = SwiftDescriptor.getSwiftErrorDescription(XMLParsingError(line: 10, column: 12, kind: .internalError))
        XCTAssertEqual("XMLParsingError(line: 10, column: 12, kind: \(SentryTestSetup.testPrefix).XMLParsingError.ErrorKind.internalError)", actual)
    }
    
    func testGetSwiftErrorDescription_StructWithOneParam() {
        let actual = SwiftDescriptor.getSwiftErrorDescription(StructWithOneParam(line: 10))
        XCTAssertEqual("StructWithOneParam(line: 10)", actual)
    }
    
    private func sanitize(_ name: AnyObject) -> String {
        return SwiftDescriptor.getObjectClassName(name)
    }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    /// The description embeds the view pointer, so we assert against the full expected string rather
    /// than checking for the absence of specific digits, which could coincidentally appear in the
    /// pointer's hex address.
    private func expectedDescription(for view: UIView, attributes: String) -> String {
        let pointer = Unmanaged.passUnretained(view).toOpaque()
        return "<\(SwiftDescriptor.getObjectClassName(view)): \(pointer); \(attributes)>"
    }

    func testGetSanitizedViewDescription_neverContainsCoordinates() {
        // Coordinates are a potential security risk, as they can leak which key a
        // user tapped on custom PIN code views, so they must never be included.
        // -- Arrange --
        let view = UIView()
        view.isOpaque = false
        view.frame = CGRect(x: 42, y: 240, width: 375, height: 812)

        // -- Act --
        let description = SwiftDescriptor.getSanitizedViewDescription(view)

        // -- Assert --
        XCTAssertFalse(description.contains("frame"), description)
        XCTAssertEqual(description, expectedDescription(for: view, attributes: "opaque = false"))
    }

    func testGetSanitizedViewDescription_whenFormattingPointer_shouldUseZeroPaddedHexAddress() throws {
        // -- Arrange --
        let view = UIView()
        let address = UInt(bitPattern: Unmanaged.passUnretained(view).toOpaque())

        // -- Act --
        let description = SwiftDescriptor.getSanitizedViewDescription(view)

        // -- Assert --
        let regex = try NSRegularExpression(pattern: "^<UIView: 0x([0-9a-f]{16}); opaque = true>$")
        let match = try XCTUnwrap(regex.firstMatch(in: description, range: NSRange(description.startIndex..., in: description)), description)
        let hexRange = try XCTUnwrap(Range(match.range(at: 1), in: description))
        XCTAssertEqual(UInt(description[hexRange], radix: 16), address)
    }

    func testGetSanitizedViewDescription_containsClassNameAndPointer() {
        // -- Arrange --
        let view = UIButton()
        view.isOpaque = false

        // -- Act --
        let description = SwiftDescriptor.getSanitizedViewDescription(view)

        // -- Assert --
        XCTAssertEqual(description, expectedDescription(for: view, attributes: "opaque = false"))
    }

    func testGetSanitizedViewDescription_reportsCustomSubclassName() {
        // -- Arrange --
        let view = PinCodeButton()

        // -- Act --
        let description = SwiftDescriptor.getSanitizedViewDescription(view)

        // -- Assert --
        XCTAssertTrue(description.contains("PinCodeButton"), description)
    }

    func testGetSanitizedViewDescription_usesSwiftBooleanForOpaque() {
        // -- Arrange --
        let opaqueView = UIView()
        opaqueView.isOpaque = true
        let transparentView = UIView()
        transparentView.isOpaque = false

        // -- Act --
        let opaqueDescription = SwiftDescriptor.getSanitizedViewDescription(opaqueView)
        let transparentDescription = SwiftDescriptor.getSanitizedViewDescription(transparentView)

        // -- Assert --
        XCTAssertEqual(opaqueDescription, expectedDescription(for: opaqueView, attributes: "opaque = true"))
        XCTAssertEqual(transparentDescription, expectedDescription(for: transparentView, attributes: "opaque = false"))
    }

    func testGetSanitizedViewDescription_includesHiddenOnlyWhenHidden() {
        // -- Arrange --
        let visibleView = UIView()
        visibleView.isOpaque = false
        visibleView.isHidden = false
        let hiddenView = UIView()
        hiddenView.isOpaque = false
        hiddenView.isHidden = true

        // -- Act --
        let visibleDescription = SwiftDescriptor.getSanitizedViewDescription(visibleView)
        let hiddenDescription = SwiftDescriptor.getSanitizedViewDescription(hiddenView)

        // -- Assert --
        XCTAssertEqual(visibleDescription, expectedDescription(for: visibleView, attributes: "opaque = false"))
        XCTAssertEqual(hiddenDescription, expectedDescription(for: hiddenView, attributes: "opaque = false; hidden = true"))
    }

    func testGetViewControllerClassName_whenGetterIsAbsent_shouldSkipProtocolCheck() {
        // -- Arrange --
        let controller = NonDescriptorViewController()
        controller.descriptorChecks = 0

        // -- Act --
        let names = (0..<3).map { _ in SwiftDescriptor.getViewControllerClassName(controller) }

        // -- Assert --
        XCTAssertEqual(names, Array(repeating: "NonDescriptorViewController", count: 3))
        XCTAssertEqual(controller.descriptorChecks, 0)
    }

    func testGetViewControllerClassName_whenDescriptorNameChanges_shouldReadCurrentName() {
        // -- Arrange --
        let controller = DescriptorViewController()
        controller.sentryName = "First screen"

        // -- Act --
        let firstName = SwiftDescriptor.getViewControllerClassName(controller)
        controller.sentryName = "Second screen"
        let secondName = SwiftDescriptor.getViewControllerClassName(controller)

        // -- Assert --
        XCTAssertEqual(firstName, "First screen")
        XCTAssertEqual(secondName, "Second screen")
    }

    func testGetViewControllerClassName_whenDescriptorIsInherited_shouldUseCustomName() {
        // -- Arrange --
        let controller = InheritedDescriptorViewController()
        controller.sentryName = "Inherited screen"

        // -- Act --
        let name = SwiftDescriptor.getViewControllerClassName(controller)

        // -- Assert --
        XCTAssertEqual(name, "Inherited screen")
    }

    func testGetViewControllerClassName_whenGetterExistsWithoutConformance_shouldUseClassName() {
        // -- Arrange --
        let controller = SelectorOnlyViewController()

        // -- Act --
        let name = SwiftDescriptor.getViewControllerClassName(controller)

        // -- Assert --
        XCTAssertEqual(name, "SelectorOnlyViewController")
    }

    private class NonDescriptorViewController: UIViewController {
        var descriptorChecks = 0

        override func conforms(to aProtocol: Protocol) -> Bool {
            if NSStringFromProtocol(aProtocol) == NSStringFromProtocol(SentryUIViewControllerDescriptor.self) {
                descriptorChecks += 1
            }
            return super.conforms(to: aProtocol)
        }
    }

    private class DescriptorViewController: UIViewController, SentryUIViewControllerDescriptor {
        var sentryName = "Custom screen"
    }

    private class InheritedDescriptorViewController: DescriptorViewController {}

    private class SelectorOnlyViewController: UIViewController {
        @objc var sentryName: String { "Not a descriptor" }
    }

    private class PinCodeButton: UIButton {}
#endif
}

enum LoginError: Error {
    case wrongUser(name: String)
    case wrongPassword
}

struct XMLParsingError: Error {
    enum ErrorKind {
        case invalidCharacter
        case mismatchedTag
        case internalError
    }

    let line: Int
    let column: Int
    let kind: ErrorKind
}

struct StructWithOneParam: Error {
    let line: Int
}
