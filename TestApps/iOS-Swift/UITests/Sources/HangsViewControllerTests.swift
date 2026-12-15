@_spi(Private) import SentrySwift
import SentrySampleShared
import XCTest

final class HangsViewControllerTests: BaseUITest {
    override var automaticallyLaunchAndTerminateApp: Bool { false }
    override var capturesSentryEnvelopes: Bool { true }

    func testCatalogHang_whenNonFatal_shouldRecoverWithoutRestarting() throws {
        // -- Arrange --
        let receiver = try XCTUnwrap(envelopeReceiver)
        launchApp(activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        app.buttons["io.sentry.ui-test.hangs.non-fatal.catalog"].tap()

        // -- Assert --
        XCTAssertTrue(app.buttons["io.sentry.ui-test.hangs.non-fatal.checkout"].isHittable)
        flushEvents()
        app.buttons["Extra"].tap()
        XCTAssertTrue(app.buttons["TOPVCBTN"].waitForExistence(timeout: 5))
        try assertHangUpload(in: receiver, handled: true)
    }

    func testCheckoutHang_whenFatal_shouldTerminateAndAllowRelaunch() throws {
        // -- Arrange --
        let receiver = try XCTUnwrap(envelopeReceiver)
        launchApp(activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        app.buttons["io.sentry.ui-test.hangs.fatal.checkout"].tap()

        // -- Assert --
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launchArguments.removeAll { $0 == SentrySDKOverrides.Special.wipeDataOnLaunch.rawValue }
        launchApp(activateBeforeLaunch: false)
        openHangs()
        flushEvents()
        try assertHangUpload(in: receiver, handled: false)
    }

    private struct Event: Decodable {
        struct Exception: Decodable {
            struct Value: Decodable {
                struct Mechanism: Decodable {
                    let type: String
                    let handled: Bool?
                }
                let mechanism: Mechanism?
            }
            let values: [Value]
        }
        let exception: Exception?
    }

    private func assertHangUpload(in receiver: LocalEnvelopeReceiver, handled: Bool) throws {
        var match: (upload: LocalEnvelopeReceiver.Upload, mechanism: Event.Exception.Value.Mechanism)?
        let receivedHang = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            for upload in receiver.receivedUploads {
                for item in upload.envelope.items where item.type() == "event" {
                    guard let data = item.data,
                          let event = try? JSONDecoder().decode(Event.self, from: data),
                          let mechanism = event.exception?.values.compactMap(\.mechanism).first(where: { $0.type == "AppHangV3" }) else { continue }
                    match = (upload, mechanism)
                    return true
                }
            }
            return false
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [receivedHang], timeout: 15), .completed, "Expected an AppHangV3 upload. Received: \(receiver.diagnostics)")
        let hang = try XCTUnwrap(match)
        XCTAssertEqual(hang.mechanism.handled, handled)
        let attachment = try XCTUnwrap(hang.upload.attachmentHeaders.first { $0.filename == "flamegraph.json" })
        XCTAssertEqual(attachment.type, "event.flamegraph")
        XCTAssertGreaterThan(attachment.byteCount, 0)
    }

    private func openHangs() {
        app.buttons["More"].tap()
        let hangs = app.staticTexts["Hangs"]
        XCTAssertTrue(hangs.waitForExistence(timeout: 5))
        hangs.tap()
    }

    private func flushEvents() {
        let flush = app.buttons["io.sentry.ui-test.hangs.flush"]
        XCTAssertTrue(flush.waitForExistence(timeout: 5))
        flush.tap()
        let status = app.staticTexts["io.sentry.ui-test.hangs.flush-status"]
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Flushed"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 10), .completed)
    }
}
