#if os(iOS) && !targetEnvironment(macCatalyst)
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import Foundation
import SentryTestUtils
import UIKit
import XCTest

class SentryViewPhotographerTests: XCTestCase {
    
    private final class SequencedDateProvider: SentryCurrentDateProvider {
        private var absoluteTimes: [UInt64]

        init(absoluteTimes: [UInt64]) {
            self.absoluteTimes = absoluteTimes
        }

        func date() -> Date { .distantPast }
        func timezoneOffset() -> Int { 0 }
        func systemTime() -> UInt64 { 0 }
        func systemUptime() -> TimeInterval { 0 }

        func getAbsoluteTime() -> UInt64 {
            absoluteTimes.removeFirst()
        }
    }

    private class TestViewRenderer: SentryViewRenderer {
        func render(view: UIView) -> UIImage {
            UIGraphicsImageRenderer(size: view.bounds.size).image { context in
                view.layer.render(in: context.cgContext)
            }
        }
    }
    
    private final class DeferredTestViewRenderer: SentryDeferredViewRenderer {
        private(set) var capturedOnMainThread: Bool?
        private(set) var createdOnMainThread: Bool?

        func render(view: UIView) -> UIImage {
            XCTFail("Expected a deferred capture")
            return UIImage()
        }

        func renderDeferred(view: UIView) -> () -> UIImage {
            capturedOnMainThread = Thread.isMainThread
            return {
                self.createdOnMainThread = Thread.isMainThread
                return UIImage()
            }
        }
    }

    private func sut(dateProvider: SentryCurrentDateProvider = SentryDefaultCurrentDateProvider()) -> SentryViewPhotographer {
        return SentryViewPhotographer(
            renderer: TestViewRenderer(),
            redactOptions: TestRedactOptions(),
            enableMaskRendererV2: false,
            dateProvider: dateProvider
        )
    }

    func testImage_whenTimed_shouldReportDurationForEachPhase() {
        // -- Arrange --
        let dateProvider = SequencedDateProvider(absoluteTimes: [0, 10_000_000, 30_000_000, 30_000_000, 60_000_000])
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        let photographer = sut(dateProvider: dateProvider)
        let expectation = expectation(description: "Image rendered")

        // -- Act --
        photographer.timedImage(view: rootView) { _, metadata in
            // -- Assert --
            XCTAssertEqual(metadata.redactDuration, 0.01, accuracy: 0.000001)
            XCTAssertEqual(metadata.renderDuration, 0.02, accuracy: 0.000001)
            XCTAssertEqual(metadata.maskDuration, 0.03, accuracy: 0.000001)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1)
    }
    
    func testImage_whenRendererIsDeferred_shouldCreateImageOffMainThread() {
        // -- Arrange --
        let renderer = DeferredTestViewRenderer()
        let photographer = SentryViewPhotographer(renderer: renderer, redactOptions: TestRedactOptions(), enableMaskRendererV2: true)
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        let expectation = expectation(description: "Image rendered")

        // -- Act --
        photographer.image(view: rootView) { _ in expectation.fulfill() }

        // -- Assert --
        wait(for: [expectation], timeout: 1)
        XCTAssertEqual(renderer.capturedOnMainThread, true)
        XCTAssertEqual(renderer.createdOnMainThread, false)
    }

    private func prepare(views: [UIView]) -> UIImage? {
        let rootView = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        rootView.backgroundColor = .white
        views.forEach(rootView.addSubview(_:))
        
        let sut = sut()
        let expect = expectation(description: "Image rendered")
        var result: UIImage?
             
        sut.image(view: rootView) { image in
            result = image
            expect.fulfill()
        }
        
        wait(for: [expect], timeout: 1)
        return result
    }
    
    func testLabelRedacted() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        
        let image = try XCTUnwrap(prepare(views: [label]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .black)
    }
    
    func testLabelNotRedactedWithOpaqueViewOnTop() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        let viewOnTop = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        viewOnTop.backgroundColor = .green
        viewOnTop.isOpaque = true
        viewOnTop.layer.isOpaque = true
        viewOnTop.layer.backgroundColor = UIColor.green.cgColor
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .green)
    }
    
    func testLabelNotRedactedWithTwoOpaqueViewsOnTop() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        let viewOnTop1 = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        viewOnTop1.backgroundColor = .red
        viewOnTop1.isOpaque = true
        viewOnTop1.layer.isOpaque = true
        viewOnTop1.layer.backgroundColor = UIColor.red.cgColor
        
        let viewOnTop2 = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        viewOnTop2.backgroundColor = .green
        viewOnTop2.isOpaque = true
        viewOnTop2.layer.isOpaque = true
        viewOnTop2.layer.backgroundColor = UIColor.green.cgColor
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop1, viewOnTop2]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .green)
    }
    
    func testLabelRedactedWithHigherZpotition() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        label.layer.zPosition = 1
        
        let viewOnTop = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        viewOnTop.backgroundColor = .green
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .black)
    }
    
    func testLabelRedactedWithNonOpaqueViewOnTop() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        let viewOnTop = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        viewOnTop.backgroundColor = .red
        viewOnTop.alpha = 0.5
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .black)
    }
    
    func testLabelRedactedWithViewOnTopTransparentBackground() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        let viewOnTop = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        viewOnTop.backgroundColor = #colorLiteral(red: 1, green: 0, blue: 0, alpha: 0.8)
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .black)
    }
    
    func testClipPartOfLabel() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 30))
        label.text = "Test"
        let viewOnTop = UIView(frame: CGRect(x: 20, y: 0, width: 20, height: 50))
        viewOnTop.backgroundColor = .green
        viewOnTop.isOpaque = true
        viewOnTop.layer.isOpaque = true
        viewOnTop.layer.backgroundColor = UIColor.green.cgColor
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop]))
        let pixel1 = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel1, .black)
        
        let pixel2 = color(at: CGPoint(x: 22, y: 10), in: image)
        assertColor(pixel2, .green)
    }
    
    func testClipPartOfLabelTopTransformed() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 30))
        label.text = "Test"
        let viewOnTop = UIView(frame: CGRect(x: 0, y: 15, width: 50, height: 20))
        viewOnTop.backgroundColor = .green
        viewOnTop.transform = CGAffineTransform(rotationAngle: 90 * .pi / 180.0)
        viewOnTop.isOpaque = true
        viewOnTop.layer.isOpaque = true
        viewOnTop.layer.backgroundColor = UIColor.green.cgColor
        
        let image = try XCTUnwrap(prepare(views: [label, viewOnTop]))
        let pixel1 = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel1, .black)
        
        let pixel2 = color(at: CGPoint(x: 22, y: 10), in: image)
        assertColor(pixel2, .green)
    }
    
    func testRedactLabelWithParentTransformed() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        label.text = "Test"
        
        let parentView = UIView(frame: CGRect(x: 0, y: 12.5, width: 50, height: 25))
        parentView.backgroundColor = .green
        parentView.transform = CGAffineTransform(rotationAngle: .pi / 2)
        parentView.isOpaque = true
        parentView.layer.isOpaque = true
        parentView.layer.backgroundColor = UIColor.green.cgColor
        parentView.addSubview(label)
        
        let image = try XCTUnwrap(prepare(views: [parentView] ))
        assertColor(.white, in: image, at: [
            CGPoint(x: 2, y: 2),
            CGPoint(x: 10, y: 2),
            CGPoint(x: 2, y: 47),
            CGPoint(x: 10, y: 47),
            CGPoint(x: 39, y: 2),
            CGPoint(x: 39, y: 47)
        ])
        
        assertColor(.black, in: image, at: [
            CGPoint(x: 13, y: 2),
            CGPoint(x: 35, y: 2),
            CGPoint(x: 13, y: 47),
            CGPoint(x: 35, y: 47)
        ])
    }
    
    func testDontRedactClippedLabel() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 25, width: 50, height: 25))
        label.text = "Test"
        
        let labelParent = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        labelParent.backgroundColor = .green
        labelParent.clipsToBounds = true
        labelParent.addSubview(label)
        
        let image = try XCTUnwrap(prepare(views: [labelParent]))
        let pixel1 = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel1, .green)
        
        let pixel2 = color(at: CGPoint(x: 10, y: 30), in: image)
        assertColor(pixel2, .white)
    }
    
    func testRedactLabelInsideClippedView() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        label.text = "Test"
        
        let labelParent = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        labelParent.backgroundColor = .green
        labelParent.clipsToBounds = true
        labelParent.addSubview(label)
        
        let image = try XCTUnwrap(prepare(views: [labelParent]))
        let pixel1 = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel1, .black)
        
        let pixel2 = color(at: CGPoint(x: 10, y: 30), in: image)
        assertColor(pixel2, .white)
    }
    
    func testSkipSameRegion() throws {
        let label1 = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        label1.text = "Test"
        label1.textColor = .red
        
        let label2 = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        label2.text = "Test"
        label2.textColor = .green
        
        let image = try XCTUnwrap(prepare(views: [label1, label2]))
        let pixel1 = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel1, .green)
    }
    
    func testLabelInsideScrollView() throws {
        let label1 = UILabel(frame: CGRect(x: 0, y: 25, width: 50, height: 25))
        label1.text = "Test"
        label1.textColor = .green
        
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        scrollView.addSubview(label1)
        scrollView.contentOffset = CGPoint(x: 0, y: 25)
        
        let image = try XCTUnwrap(prepare(views: [scrollView]))
        let pixel1 = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel1, .green)
    }
    
    func testHeaderLabelRedacted_whenOpaqueCardIsClippedInsideScrollView() throws {
        let headerLabel = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 20))
        headerLabel.text = "Test"
        headerLabel.backgroundColor = .blue

        let card = UIView(frame: CGRect(x: 0, y: -20, width: 50, height: 40))
        card.backgroundColor = .green
        card.isOpaque = true
        card.layer.isOpaque = true
        card.layer.backgroundColor = UIColor.green.cgColor

        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 20, width: 50, height: 30))
        scrollView.addSubview(card)

        let image = try XCTUnwrap(prepare(views: [headerLabel, scrollView]))

        assertColor(.black, in: image, at: [
            CGPoint(x: 5, y: 10),
            CGPoint(x: 25, y: 10),
            CGPoint(x: 45, y: 10)
        ])
    }

    func testOpaqueClipOutStillOccludesLowerRedaction_whenInsideClippedIntersection() throws {
        let lowerLabel = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 30))
        lowerLabel.text = "Test"

        let card = UIView(frame: CGRect(x: 0, y: -20, width: 50, height: 40))
        card.backgroundColor = .green
        card.isOpaque = true
        card.layer.isOpaque = true
        card.layer.backgroundColor = UIColor.green.cgColor

        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 20, width: 50, height: 30))
        scrollView.addSubview(lowerLabel)
        scrollView.addSubview(card)

        let image = try XCTUnwrap(prepare(views: [scrollView]))

        assertColor(.green, in: image, at: [CGPoint(x: 10, y: 30), CGPoint(x: 40, y: 30)])
        assertColor(.black, in: image, at: [CGPoint(x: 10, y: 45), CGPoint(x: 40, y: 45)])
        assertColor(.white, in: image, at: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 10)])
    }
    
    func testNotMaskingLabelInsideClippedViewHiddenByAnOpaqueExternalView() throws {
        let topView = UIView(frame: CGRect(x: 25, y: 0, width: 25, height: 25))
        topView.backgroundColor = .green
        topView.isOpaque = true
        topView.layer.isOpaque = true
        topView.layer.backgroundColor = UIColor.green.cgColor
        
        let label1 = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        label1.text = "Test"
        label1.textColor = .black
        
        let parentView = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 25))
        parentView.addSubview(label1)
        parentView.clipsToBounds = true
        
        let image = try XCTUnwrap(prepare(views: [parentView, topView]))
        
        assertColor(.green, in: image, at: [
            CGPoint(x: 27, y: 3),
            CGPoint(x: 27, y: 22),
            CGPoint(x: 35, y: 12),
            CGPoint(x: 47, y: 3),
            CGPoint(x: 47, y: 22)
        ])
        
        assertColor(.black, in: image, at: [
            CGPoint(x: 3, y: 3),
            CGPoint(x: 3, y: 22),
            CGPoint(x: 12, y: 12),
            CGPoint(x: 22, y: 3),
            CGPoint(x: 22, y: 22)
        ])
    }
    
    func testLabelRedactedStackedHierarchy() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
        label.text = "Test"
        
        let bottomView = UIView(frame: CGRect(x: 5, y: 5, width: 40, height: 40))
        bottomView.clipsToBounds = true
        bottomView.backgroundColor = .white
        
        let middleView = UIView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        middleView.clipsToBounds = true
        middleView.backgroundColor = .white
        
        let topView = UIView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        topView.clipsToBounds = true
        topView.backgroundColor = .white
                
        bottomView.addSubview(middleView)
        middleView.addSubview(topView)
        topView.addSubview(label)
        
        let image = try XCTUnwrap(prepare(views: [bottomView]))
        let pixel = color(at: CGPoint(x: 10, y: 10), in: image)
        
        assertColor(pixel, .black)
    }
    
    private func assertColor(_ color: UIColor, in image: UIImage, at points: [CGPoint]) {
        points.forEach {
            let pixel = self.color(at: $0, in: image)
            assertColor(color, pixel)
        }
    }
    
    private func assertColor(_ color1: UIColor, _ color2: UIColor) {
        let sRGBColor1 = color1.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)
        let sRGBColor2 = color2.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)

        XCTAssertEqual(sRGBColor1, sRGBColor2)
    }
    
    private func color(at point: CGPoint, in image: UIImage) -> UIColor {
        guard let pixel = imagePixel(at: point, in: image) else {
            return .clear
        }

        return UIColor(red: pixel.red, green: pixel.green, blue: pixel.blue, alpha: pixel.alpha)
    }
}

#endif
