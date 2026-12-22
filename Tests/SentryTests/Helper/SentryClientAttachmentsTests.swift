@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

final class SentryClientAttachmentsTests: XCTestCase {

    private let currentScopeStorage = SentryCurrentScopeStorage()

    func testPopulateHintAttachments_whenEventIsFromCurrentProcess_shouldCombineScopesAndHint() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        let shared = attachment("shared")
        let scopeOnly = attachment("scope")
        let currentScopeOnly = attachment("current")
        let hintOnly = attachment("hint")
        let scope = Scope()
        scope.addAttachment(shared)
        scope.addAttachment(scopeOnly)
        let currentScope = Scope()
        currentScope.addAttachment(shared)
        currentScope.addAttachment(currentScopeOnly)
        let hint = Hint()
        hint.attachments = [hintOnly]

        // -- Act --
        currentScopeStorage.withScope(currentScope) {
            sut.populateHintAttachments(hint, scope: scope, isFromPreviousProcess: false)
        }

        // -- Assert --
        XCTAssertEqual(hint.attachments.map { $0.filename }, ["shared", "scope", "current", "hint"])
    }

    func testPopulateHintAttachments_whenEventIsFromPreviousProcess_shouldOnlyKeepHintAttachments() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        let scope = Scope()
        scope.addAttachment(attachment("scope"))
        let currentScope = Scope()
        currentScope.addAttachment(attachment("current"))
        let hint = Hint()
        hint.attachments = [attachment("hint")]

        // -- Act --
        currentScopeStorage.withScope(currentScope) {
            sut.populateHintAttachments(hint, scope: scope, isFromPreviousProcess: true)
        }

        // -- Assert --
        XCTAssertEqual(hint.attachments.map { $0.filename }, ["hint"])
    }

    func testProcessAttachments_whenNoProcessors_shouldReturnAttachments() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        let attachments = [attachment("first")]

        // -- Act --
        let result = sut.processAttachments(attachments, for: Event())

        // -- Assert --
        XCTAssertEqual(result, attachments)
    }

    func testProcessAttachments_whenMultipleProcessors_shouldChainThemInOrder() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        sut.addProcessor(TestProcessor { $0 + [self.attachment("second")] })
        sut.addProcessor(TestProcessor { $0.map { self.attachment("\($0.filename)-processed") } })

        // -- Act --
        let result = sut.processAttachments([attachment("first")], for: Event())

        // -- Assert --
        XCTAssertEqual(result.map { $0.filename }, ["first-processed", "second-processed"])
    }

    func testProcessAttachments_whenProcessorReturnsOtherObjects_shouldIgnoreItsResult() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        sut.addProcessor(TestProcessor { _ in ["not an attachment"] })
        let attachments = [attachment("first")]

        // -- Act --
        let result = sut.processAttachments(attachments, for: Event())

        // -- Assert --
        XCTAssertEqual(result, attachments)
    }

    func testRemoveProcessor_shouldOnlyRemoveThatProcessor() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        let first = TestProcessor { $0 }
        let second = TestProcessor { $0 }
        sut.addProcessor(first)
        sut.addProcessor(second)

        // -- Act --
        sut.removeProcessor(first)

        // -- Assert --
        XCTAssertEqual(sut.processors.count, 1)
        XCTAssertIdentical(sut.processors.first as AnyObject, second)
    }

    func testAddProcessor_whenObjectIsNotAProcessor_shouldIgnoreIt() {
        // -- Arrange --
        let sut = SentryClientAttachments(currentScopeStorage: currentScopeStorage)

        // -- Act --
        sut.addProcessor(NSObject())

        // -- Assert --
        XCTAssertEqual(sut.processors.count, 0)
    }

    private func attachment(_ filename: String) -> Attachment {
        Attachment(data: Data(), filename: filename)
    }

    private final class TestProcessor: NSObject, SentryClientAttachmentProcessor {
        private let callback: ([Attachment]) -> [Any]

        init(callback: @escaping ([Attachment]) -> [Any]) {
            self.callback = callback
        }

        func processAttachments(_ attachments: [Any], for event: Any) -> [Any] {
            callback(attachments as? [Attachment] ?? [])
        }
    }
}
