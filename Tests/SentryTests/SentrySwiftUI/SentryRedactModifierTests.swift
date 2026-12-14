#if canImport(UIKit) && canImport(SwiftUI) && (os(iOS) || os(tvOS))
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@testable import Sentry
#endif
import SwiftUI
import XCTest

class SentryRedactModifierTests: XCTestCase {
    func testViewMask() throws {
        // -- Arrange --
        let text = Text("Hello, World!")
        // -- Act --
        let redactedText = text.sentryReplayMask()
        // -- Assert --
        // We can not use the `type(of:)` or `is` to compare the response, because the type is erased to `AnyView`.
        let typeOfRedactedText = String(describing: redactedText)

        // As the actual type is part of SwiftUI and somewhat unpredictable, we need to have multiple assertions.
        // Eventually this can be replaced with a more stable solution.
        #if SWIFT_PACKAGE
        let sdkModule = "SentrySwift"
        #else
        let sdkModule = "Sentry"
        #endif
        let candidates = [
            "ModifiedContent<Text, SentryReplayModifier>",
            "SwiftUI.ModifiedContent<SwiftUI.Text, \(sdkModule).SentryReplayModifier>"
        ]
        XCTAssertTrue(
            candidates.contains(where: { typeOfRedactedText.contains($0) }),
            "Type did not match candidates: \(typeOfRedactedText)"
        )
    }
    
    func testViewUnmask() throws {
        // -- Arrange --
        let text = Text("Hello, World!")
        // -- Act --
        let redactedText = text.sentryReplayUnmask()
        // -- Assert --
        // We can not use the `type(of:)` or `is` to compare the response, because the type is erased to `AnyView`.
        let typeOfRedactedText = String(describing: redactedText)
        // As the actual type is part of SwiftUI and somewhat unpredictable, we need to have multiple assertions.
        // Eventually this can be replaced with a more stable solution.
        #if SWIFT_PACKAGE
        let sdkModule = "SentrySwift"
        #else
        let sdkModule = "Sentry"
        #endif
        let candidates = [
            "ModifiedContent<Text, SentryReplayModifier>",
            "SwiftUI.ModifiedContent<SwiftUI.Text, \(sdkModule).SentryReplayModifier>"
        ]
        XCTAssertTrue(
            candidates.contains(where: { typeOfRedactedText.contains($0) }),
            "Type did not match candidates: \(typeOfRedactedText)"
        )
    }
}

#endif
