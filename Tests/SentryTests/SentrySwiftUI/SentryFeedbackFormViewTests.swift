#if canImport(UIKit) && canImport(SwiftUI) && !SENTRY_NO_UI_FRAMEWORK && os(iOS)
#if SWIFT_PACKAGE
@_spi(Private) @testable import Sentry
#else
@testable import Sentry
#endif
import SwiftUI
import XCTest

final class SentryFeedbackFormViewTests: XCTestCase {
    func testSentryFeedback_whenCalled_shouldReturnFeedbackModifier() {
        // -- Arrange --
        let text = Text("Hello, World!")

        // -- Act --
        let modifiedText = text.sentryFeedback(isPresented: .constant(false))

        // -- Assert --
        assertIsFeedbackModifier(modifiedText)
    }

    func testSentryFeedback_whenScreenshotPassed_shouldReturnFeedbackModifier() {
        // -- Arrange --
        let text = Text("Hello, World!")

        // -- Act --
        let modifiedText = text.sentryFeedback(isPresented: .constant(false), screenshot: nil)

        // -- Assert --
        assertIsFeedbackModifier(modifiedText)
    }

    func testFeedbackFormView_whenConfigurePassed_shouldStoreConfiguration() {
        // -- Arrange --
        var configureCalls = 0

        // -- Act --
        let sut = SentryFeedbackFormView { _ in
            configureCalls += 1
        }
        sut.configure?(SentryFeedbackConfiguration())

        // -- Assert --
        XCTAssertEqual(configureCalls, 1)
    }

    func testFeedbackFormModifier_whenConfigurePassed_shouldStoreConfiguration() {
        // -- Arrange --
        var configureCalls = 0

        // -- Act --
        let sut = SentryFeedbackFormModifier(
            isPresented: .constant(false),
            screenshot: nil,
            configure: { _ in configureCalls += 1 })
        sut.configure?(SentryFeedbackConfiguration())

        // -- Assert --
        XCTAssertEqual(configureCalls, 1)
    }

    func testSentryFeedback_whenConfigurePassed_shouldReturnFeedbackModifier() {
        // -- Arrange --
        let text = Text("Hello, World!")

        // -- Act --
        let modifiedText = text.sentryFeedback(isPresented: .constant(false)) { _ in }

        // -- Assert --
        assertIsFeedbackModifier(modifiedText)
    }

    private func assertIsFeedbackModifier(_ view: some View) {
        let typeDescription = String(describing: view)
        let sdkModule = "Sentry"
        let candidates = [
            "ModifiedContent<Text, SentryFeedbackFormModifier>",
            "SwiftUI.ModifiedContent<SwiftUI.Text, \(sdkModule).SentryFeedbackFormModifier>"
        ]
        XCTAssertTrue(
            candidates.contains(where: { typeDescription.contains($0) }),
            "Type did not match candidates: \(typeDescription)"
        )
    }
}
#endif
