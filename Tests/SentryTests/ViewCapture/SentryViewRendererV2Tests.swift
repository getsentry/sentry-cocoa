#if os(iOS) && !targetEnvironment(macCatalyst)
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@testable import Sentry
#endif
import UIKit
import XCTest

final class SentryViewRendererV2Tests: XCTestCase {

    func testRender_whenUsingDrawHierarchy_shouldUseDrawHierarchyAtScreenScale() throws {
        // -- Arrange --
        //
        // DrawHierarchyView output (* = asserted pixel):
        //
        //  x=0              x=20             x=40
        //   +-----------------+-----------------+
        //   | red             | blue            |
        //   |  * x=5          |          * x=30 |
        //   +-----------------+-----------------+
        //
        // The overriding view draws both halves through drawHierarchy.
        let view = DrawHierarchyView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))

        let window = hostInWindow(view)
        defer { window.isHidden = true }
        let sut = SentryViewRendererV2(enableFastViewRendering: false)

        // -- Act --
        let image = sut.render(view: view)

        // -- Assert --
        XCTAssertEqual(view.drawnRect, view.bounds)
        XCTAssertEqual(view.drawnAfterScreenUpdates, false)
        XCTAssertEqual(image.size, view.bounds.size)
        XCTAssertEqual(image.scale, window.screen.scale)
        XCTAssertEqual(try XCTUnwrap(image.cgImage).width, Int(view.bounds.width * window.screen.scale))
        // The pixel helper reads raw device RGB bytes, which the mask renderer produces from the capture.
        let maskedImage = SentryMaskRendererV2().maskScreenshot(screenshot: image, size: image.size, masking: [], scale: image.scale)
        assertImagePixelColor(.red, at: CGPoint(x: 5, y: 10), in: maskedImage)
        assertImagePixelColor(.blue, at: CGPoint(x: 30, y: 10), in: maskedImage)
    }

    func testRender_whenUsingDrawHierarchy_shouldUseDisplayP3Bitmap() throws {
        // -- Arrange --
        let view = DrawHierarchyView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
        let window = hostInWindow(view)
        defer { window.isHidden = true }
        let sut = SentryViewRendererV2(enableFastViewRendering: false)

        // -- Act --
        let image = sut.render(view: view)

        // -- Assert --
        let colorSpace = try XCTUnwrap(image.cgImage?.colorSpace)
        XCTAssertEqual(colorSpace.name, CGColorSpace.displayP3)
    }

    func testRenderDeferred_whenViewChangesBeforeImageIsCreated_shouldKeepCapturedAppearance() throws {
        // -- Arrange --
        let view = DrawHierarchyView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
        let window = hostInWindow(view)
        defer { window.isHidden = true }
        let sut = SentryViewRendererV2(enableFastViewRendering: false)

        // -- Act --
        let makeImage = sut.renderDeferred(view: view)
        view.leftColor = .green
        view.frame.size = CGSize(width: 10, height: 10)
        let image = createInBackground(makeImage)

        // -- Assert --
        XCTAssertEqual(image.size, CGSize(width: 40, height: 20))
        XCTAssertEqual(image.scale, window.screen.scale)
        let maskedImage = SentryMaskRendererV2().maskScreenshot(screenshot: image, size: image.size, masking: [], scale: image.scale)
        assertImagePixelColor(.red, at: CGPoint(x: 5, y: 10), in: maskedImage)
        assertImagePixelColor(.blue, at: CGPoint(x: 30, y: 10), in: maskedImage)
    }

    func testRenderDeferred_whenUsingDrawHierarchy_shouldUse8BitDisplayP3Bitmap() throws {
        // -- Arrange --
        let view = DrawHierarchyView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
        let window = hostInWindow(view)
        defer { window.isHidden = true }
        let sut = SentryViewRendererV2(enableFastViewRendering: false)

        // -- Act --
        let makeImage = sut.renderDeferred(view: view)

        // -- Assert --
        XCTAssertEqual(view.drawnRect, view.bounds)
        XCTAssertEqual(view.drawnAfterScreenUpdates, false)
        let cgImage = try XCTUnwrap(createInBackground(makeImage).cgImage)
        XCTAssertEqual(cgImage.width, Int(view.bounds.width * window.screen.scale))
        XCTAssertEqual(cgImage.bitsPerComponent, 8)
        XCTAssertEqual(cgImage.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testRenderDeferred_whenUsingFastRendering_shouldRenderSublayers() {
        // -- Arrange --
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
        view.backgroundColor = .red
        let subview = UIView(frame: CGRect(x: 20, y: 0, width: 20, height: 20))
        subview.backgroundColor = .blue
        view.addSubview(subview)
        let window = hostInWindow(view)
        defer { window.isHidden = true }
        let sut = SentryViewRendererV2(enableFastViewRendering: true)

        // -- Act --
        let image = sut.renderDeferred(view: view)()

        // -- Assert --
        assertImagePixelColor(.red, at: CGPoint(x: 5, y: 10), in: image)
        assertImagePixelColor(.blue, at: CGPoint(x: 30, y: 10), in: image)
    }

    func testRenderDeferred_whenViewIsEmpty_shouldReturnEmptyImage() {
        // -- Arrange --
        let sut = SentryViewRendererV2(enableFastViewRendering: false)

        // -- Act --
        let image = sut.renderDeferred(view: UIView(frame: .zero))()

        // -- Assert --
        XCTAssertEqual(image.size, .zero)
    }

    func testRender_whenUsingFastRendering_shouldRenderSublayers() {
        // -- Arrange --
        //
        // Layer hierarchy:
        //
        //  Red parent:     x=0 +-----------------------------------+ x=40
        //  Blue subview:                    x=20 +-----------------+ x=40
        //
        // Expected composite (* = asserted pixel):
        //
        //                    x=0              x=20             x=40
        //                     +-----------------+-----------------+
        //                     | red             | blue subview    |
        //                     |  * x=5          |          * x=30 |
        //                     +-----------------+-----------------+
        //
        // The blue half must come from the subview's layer, not the parent layer.
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
        view.backgroundColor = .red

        let subview = UIView(frame: CGRect(x: 20, y: 0, width: 20, height: 20))
        subview.backgroundColor = .blue
        view.addSubview(subview)

        let window = hostInWindow(view)
        defer { window.isHidden = true }
        let sut = SentryViewRendererV2(enableFastViewRendering: true)

        // -- Act --
        let image = sut.render(view: view)

        // -- Assert --
        assertImagePixelColor(.red, at: CGPoint(x: 5, y: 10), in: image)
        assertImagePixelColor(.blue, at: CGPoint(x: 30, y: 10), in: image)
    }

    private final class DrawHierarchyView: UIView {
        var leftColor = UIColor.red
        var drawnRect: CGRect?
        var drawnAfterScreenUpdates: Bool?

        override func drawHierarchy(in rect: CGRect, afterScreenUpdates afterUpdates: Bool) -> Bool {
            drawnRect = rect
            drawnAfterScreenUpdates = afterUpdates

            leftColor.setFill()
            UIRectFill(bounds)
            UIColor.blue.setFill()
            UIRectFill(CGRect(x: bounds.midX, y: 0, width: bounds.width / 2, height: bounds.height))
            return true
        }
    }

    private func createInBackground(_ makeImage: @escaping () -> UIImage) -> UIImage {
        let expectation = expectation(description: "Image created")
        var image = UIImage()
        DispatchQueue.global().async {
            image = makeImage()
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        return image
    }

    private func hostInWindow(_ view: UIView) -> UIWindow {
        let viewController = UIViewController()
        viewController.view = view

        let window = UIWindow(frame: view.bounds)
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        return window
    }

}
#endif
