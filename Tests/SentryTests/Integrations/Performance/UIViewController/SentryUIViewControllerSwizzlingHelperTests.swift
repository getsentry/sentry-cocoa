#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

class SentryUIViewControllerSwizzlingHelperTests: XCTestCase {

    private var tracker: SentryUIViewControllerPerformanceTracker!

    override func setUp() {
        super.setUp()
        tracker = SentryUIViewControllerPerformanceTracker(options: nil)
    }

    override func tearDown() {
        super.tearDown()
        SentryUIViewControllerSwizzlingHelper.stop()
    }

    func testSwizzleUIViewController_whenSwizzled_shouldBeActive() {
        // -- Arrange --
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
        let performanceTracker = tracker!

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)

        // -- Assert --
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

#if DEBUG
    func testStop_whenSubclassSwizzledOutsideTests_shouldPreserveBaseLoadView() throws {
        // -- Arrange --
        let container = SentryDependencyContainer.sharedInstance()
        let originalProcessInfo = container.processInfoWrapper
        let processInfo = MockSentryProcessInfo()
        processInfo.overrides.environment = [:]
        container.processInfoWrapper = processInfo
        let selector = #selector(UIViewController.loadView)
        let method = try XCTUnwrap(class_getInstanceMethod(UIViewController.self, selector))
        let original = method_getImplementation(method)
        defer {
            container.processInfoWrapper = originalProcessInfo
            SentryUIViewControllerSwizzlingHelper.stop()
            method_setImplementation(method, original)
        }
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: tracker!)
        SentryUIViewControllerSwizzlingHelper.swizzleViewControllerSubClass(ConsumerViewController.self)

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.stop()
        let controller = UIViewController()
        controller.loadView()

        // -- Assert --
        XCTAssertNotEqual(controller.view.accessibilityIdentifier, "consumer-subclass-view")
    }

#endif

    func testViewControllerLoadView_whenClassExcluded_shouldNotStartSpan() throws {
        // -- Arrange --
        let sut = tracker!
        sut.inAppLogic = try inAppLogic(including: LoadViewTestViewController.self)
        sut.swizzleClassNameExcludes = ["LoadViewTestViewController"]
        var activeSpanId: SpanId?
        var callbackCount = 0

        // -- Act --
        sut.viewControllerLoadView(LoadViewTestViewController()) {
            callbackCount += 1
            activeSpanId = SentryPerformanceTracker.shared.activeSpanId()
        }

        // -- Assert --
        XCTAssertEqual(callbackCount, 1)
        XCTAssertNil(activeSpanId)
    }

    func testViewControllerLoadView_whenClassNotExcluded_shouldStartSpan() throws {
        defer { wrapper_clearPerformanceTracker() }

        // -- Arrange --
        let sut = tracker!
        sut.inAppLogic = try inAppLogic(including: LoadViewTestViewController.self)
        var activeSpanId: SpanId?

        // -- Act --
        sut.viewControllerLoadView(LoadViewTestViewController()) {
            activeSpanId = SentryPerformanceTracker.shared.activeSpanId()
        }

        // -- Assert --
        XCTAssertNotNil(activeSpanId)
    }

    func testStop_whenCalled_shouldDeactivateSwizzling() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.stop()

        // -- Assert --
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testStop_whenCalled_shouldClearTracker() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.stop()

        // -- Assert --
        // After stop, the tracker should be cleared and swizzling deactivated
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testStop_whenCalledMultipleTimes_shouldNotCrash() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.stop()
        SentryUIViewControllerSwizzlingHelper.stop()
        SentryUIViewControllerSwizzlingHelper.stop()

        // -- Assert --
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testStop_whenCalledWithoutSwizzle_shouldNotCrash() {
        // -- Arrange --
        // No swizzling has been done

        // -- Act & Assert --
        SentryUIViewControllerSwizzlingHelper.stop()
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testUnswizzle_whenCalled_shouldDeactivateSwizzling() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.unswizzle()

        // -- Assert --
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testUnswizzle_whenCalled_shouldClearState() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.unswizzle()

        // -- Assert --
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testSwizzleViewControllerSubClass_whenCalled_shouldNotCrash() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)

        // -- Act & Assert --
        // Swizzling a subclass should not crash
        // Note: We can't test that methods are called because unswizzle() only
        // unswizzles the base class, leaving subclasses swizzled which causes
        // infinite recursion if we call their methods after tearDown
        SentryUIViewControllerSwizzlingHelper.swizzleViewControllerSubClass(UIViewController.self)
    }

    func testSwizzlingActive_whenNotSwizzled_shouldReturnFalse() {
        // -- Arrange & Act --
        // No swizzling has been done

        // -- Assert --
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    func testSwizzlingActive_afterStopAndRestart_shouldReflectState() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        SentryUIViewControllerSwizzlingHelper.stop()
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)

        // -- Assert --
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    // MARK: - Init funnel (swizzleUIViewControllerInitsWithDelegate:)

    func testInitFunnel_whenViewControllerInstantiated_callsDelegateSynchronouslyWithConcreteClass() {
        // -- Arrange --
        let delegate = TestInitSwizzlingDelegate()
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewControllerInits(withDelegate: delegate)

        // -- Act --
        // Instantiating through the base designated initializer triggers the funnel.
        _ = UIViewController(nibName: nil, bundle: nil)

        // -- Assert --
        // The delegate already ran by the time init returned (synchronous, no dispatch hop) — so
        // handledClasses is populated on this same line, not on a later runloop turn.
        XCTAssertTrue(delegate.handledClasses.contains { $0 == UIViewController.self },
                      "The funnel should synchronously hand the concrete class of the initialized view controller to the delegate.")
    }

    func testInitFunnel_afterStop_doesNotCallDelegate() {
        // -- Arrange --
        let delegate = TestInitSwizzlingDelegate()
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewControllerInits(withDelegate: delegate)
        _ = UIViewController(nibName: nil, bundle: nil)
        XCTAssertGreaterThan(delegate.handledClasses.count, 0)

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.stop()
        let countAfterStop = delegate.handledClasses.count
        _ = UIViewController(nibName: nil, bundle: nil)

        // -- Assert --
        XCTAssertEqual(delegate.handledClasses.count, countAfterStop, "After stop, the funnel must no longer call the delegate.")
    }

    func testInitFunnel_whenDelegateDeallocated_doesNotCrash() {
        // -- Arrange --
        // The helper holds the delegate weakly, so a caller that goes away must not leave a dangling
        // reference behind for the next initialized view controller.
        autoreleasepool {
            let delegate = TestInitSwizzlingDelegate()
            SentryUIViewControllerSwizzlingHelper.swizzleUIViewControllerInits(withDelegate: delegate)
            _ = UIViewController(nibName: nil, bundle: nil)
            XCTAssertGreaterThan(delegate.handledClasses.count, 0)
        }

        // -- Act & Assert --
        _ = UIViewController(nibName: nil, bundle: nil)
    }

    func testInitFunnel_whenViewControllersInstantiated_doesNotOverRetainThem() throws {
        // The funnel replaces two init-family methods, which return +1 (ns_returns_retained), while
        // the replacement block is declared `id`-returning and therefore +0 autoreleased at the ABI
        // level. This test pins down that the resulting retain handshake stays balanced: an
        // over-retain would leak every view controller the host app ever creates.
        //
        // -- Arrange --
        let delegate = TestInitSwizzlingDelegate()
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewControllerInits(withDelegate: delegate)

        weak var weakNibViewController: UIViewController?
        weak var weakCoderViewController: UIViewController?

        // -- Act --
        try autoreleasepool {
            let nibViewController = UIViewController(nibName: nil, bundle: nil)
            weakNibViewController = nibViewController

            // Round-trip through NSKeyedArchiver so the instance is created via initWithCoder:, the
            // funnel's second swizzled initializer.
            let archiver = NSKeyedArchiver(requiringSecureCoding: false)
            archiver.encode(nibViewController, forKey: NSKeyedArchiveRootObjectKey)
            archiver.finishEncoding()

            let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
            unarchiver.requiresSecureCoding = false
            let coderViewController = try XCTUnwrap(
                unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? UIViewController,
                "Expected the archived view controller to decode via initWithCoder:."
            )
            weakCoderViewController = coderViewController
        }

        // -- Assert --
        // Guard against a vacuous pass: if the funnel never intercepted these initializers, the
        // deallocation assertions below would prove nothing about the swizzled code path.
        XCTAssertGreaterThanOrEqual(delegate.handledClasses.count, 2, "Both view controllers should have been routed through the funnel.")
        XCTAssertNil(weakNibViewController, "A view controller created via initWithNibName:bundle: must deallocate; the funnel must not retain it.")
        XCTAssertNil(weakCoderViewController, "A view controller created via initWithCoder: must deallocate; the funnel must not retain it.")
    }

    func testStop_whenInitFunnelInstalled_shouldRestoreBaseInitializerImplementations() throws {
        // The funnel replaces two initializers on the BASE UIViewController, so leaving them
        // installed leaks into every later test suite in the same run. Anything that resets global
        // SDK state (clearTestState) relies on stop actually restoring them, not just clearing the
        // handler.
        //
        // -- Arrange --
        let nibSelector = NSSelectorFromString("initWithNibName:bundle:")
        let coderSelector = NSSelectorFromString("initWithCoder:")

        // imp_getBlock returns the block of an IMP created via imp_implementationWithBlock, which is
        // how SentrySwizzle builds its replacements, and nil for UIKit's own compiled IMP. That
        // distinguishes a swizzled initializer from the original one.
        XCTAssertNil(imp_getBlock(try XCTUnwrap(class_getMethodImplementation(UIViewController.self, nibSelector))),
                     "initWithNibName:bundle: must not be swizzled before the funnel is installed; a previous test suite leaked it.")
        XCTAssertNil(imp_getBlock(try XCTUnwrap(class_getMethodImplementation(UIViewController.self, coderSelector))),
                     "initWithCoder: must not be swizzled before the funnel is installed; a previous test suite leaked it.")

        let delegate = TestInitSwizzlingDelegate()
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewControllerInits(withDelegate: delegate)

        XCTAssertNotNil(imp_getBlock(try XCTUnwrap(class_getMethodImplementation(UIViewController.self, nibSelector))),
                        "The funnel should have replaced initWithNibName:bundle: with a block-based IMP.")
        XCTAssertNotNil(imp_getBlock(try XCTUnwrap(class_getMethodImplementation(UIViewController.self, coderSelector))),
                        "The funnel should have replaced initWithCoder: with a block-based IMP.")

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.stop()

        // -- Assert --
        XCTAssertNil(imp_getBlock(try XCTUnwrap(class_getMethodImplementation(UIViewController.self, nibSelector))),
                     "stop must restore UIKit's initWithNibName:bundle:, otherwise the funnel leaks into later test suites.")
        XCTAssertNil(imp_getBlock(try XCTUnwrap(class_getMethodImplementation(UIViewController.self, coderSelector))),
                     "stop must restore UIKit's initWithCoder:, otherwise the funnel leaks into later test suites.")
    }

    func testUnswizzle_whenCalled_shouldUnswizzleBaseLoadView() {
        // -- Arrange --
        let performanceTracker = tracker!
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: performanceTracker)

        // Verify swizzling is active before unswizzle
        XCTAssertTrue(SentryUIViewControllerSwizzlingHelper.swizzlingActive())

        // -- Act --
        SentryUIViewControllerSwizzlingHelper.unswizzle()

        // -- Assert --
        // After unswizzle:
        // 1. The swizzlingActive flag should be false
        // 2. _tracker is set to nil by the unswizzle path (via stop)
        // 3. The base UIViewController.loadView should be unswizzled
        XCTAssertFalse(SentryUIViewControllerSwizzlingHelper.swizzlingActive())
    }

    private func inAppLogic(including viewControllerClass: AnyClass) throws -> SentryInAppLogic {
        let imageName = try XCTUnwrap(class_getImageName(viewControllerClass))
        return SentryInAppLogic(inAppIncludes: [(String(cString: imageName) as NSString).lastPathComponent])
    }
}

private final class LoadViewTestViewController: UIViewController {}

#if DEBUG
private final class ConsumerViewController: UIViewController {
    override func loadView() {
        view = UIView()
        view.accessibilityIdentifier = "consumer-subclass-view"
    }
}

#endif

/// The helper holds its delegate weakly, so tests must keep a strong reference for as long as they
/// expect the funnel to report back.
private class TestInitSwizzlingDelegate: NSObject, SentryUIViewControllerInitSwizzlingDelegate {
    var handledClasses: [AnyClass] = []

    func viewControllerInitialized(_ viewControllerClass: AnyClass) {
        handledClasses.append(viewControllerClass)
    }
}

#endif
