#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

// Lifecycle swizzles on a subclass stay installed for the lifetime of the process, so every test
// uses view controller classes of its own.
final class SentryUIViewControllerSwizzlingTests: XCTestCase {

    private let loadViewSelector = #selector(UIViewController.loadView)
    private let viewDidLoadSelector = #selector(UIViewController.viewDidLoad)

    override func tearDown() {
        super.tearDown()
        SentryUIViewControllerSwizzlingHelper.stop()
    }

    func testViewControllerInitialized_whenLoadViewInheritedFromInAppSuperclass_shouldSwizzleSuperclassLoadView() throws {
        // -- Arrange --
        let sut = try makeSut()
        let originalLoadView = try implementation(of: loadViewSelector, in: InheritedLoadViewBaseViewController.self)

        // -- Act --
        sut.viewControllerInitialized(InheritedLoadViewLeafViewController.self)

        // -- Assert --
        XCTAssertNotEqual(
            try implementation(of: loadViewSelector, in: InheritedLoadViewBaseViewController.self),
            originalLoadView,
            "The custom loadView of the in-app base class must be wrapped, so its work is part of the ui.load transaction."
        )
    }

    func testViewControllerInitialized_whenSuperclassChainHasSeveralInAppClasses_shouldSwizzleAllOfThem() throws {
        // -- Arrange --
        let sut = try makeSut()
        let originalRoot = try implementation(of: viewDidLoadSelector, in: ChainRootViewController.self)
        let originalMiddle = try implementation(of: viewDidLoadSelector, in: ChainMiddleViewController.self)
        let originalLeaf = try implementation(of: viewDidLoadSelector, in: ChainLeafViewController.self)

        // -- Act --
        sut.viewControllerInitialized(ChainLeafViewController.self)

        // -- Assert --
        XCTAssertNotEqual(try implementation(of: viewDidLoadSelector, in: ChainRootViewController.self), originalRoot)
        XCTAssertNotEqual(try implementation(of: viewDidLoadSelector, in: ChainMiddleViewController.self), originalMiddle)
        XCTAssertNotEqual(try implementation(of: viewDidLoadSelector, in: ChainLeafViewController.self), originalLeaf)
    }

    func testViewControllerInitialized_whenSuperclassExcluded_shouldNotSwizzleSuperclass() throws {
        // -- Arrange --
        let sut = try makeSut { $0.swizzleClassNameExcludes = ["ExcludedBaseViewController"] }
        let originalBase = try implementation(of: loadViewSelector, in: ExcludedBaseViewController.self)
        let originalLeaf = try implementation(of: viewDidLoadSelector, in: IncludedLeafViewController.self)

        // -- Act --
        sut.viewControllerInitialized(IncludedLeafViewController.self)

        // -- Assert --
        XCTAssertEqual(try implementation(of: loadViewSelector, in: ExcludedBaseViewController.self), originalBase)
        XCTAssertNotEqual(try implementation(of: viewDidLoadSelector, in: IncludedLeafViewController.self), originalLeaf)
    }

    func testViewControllerInitialized_whenInAppSubclass_shouldNotSwizzleUIViewControllerLifecycle() throws {
        // -- Arrange --
        let sut = try makeSut()
        let originalViewDidLoad = try implementation(of: viewDidLoadSelector, in: UIViewController.self)

        // -- Act --
        sut.viewControllerInitialized(UIKitParentLeafViewController.self)

        // -- Assert --
        XCTAssertEqual(try implementation(of: viewDidLoadSelector, in: UIViewController.self), originalViewDidLoad)
    }

    func testViewControllerInitialized_whenSuperclassLoadViewSwizzled_shouldCallCustomLoadViewOnce() throws {
        // -- Arrange --
        let sut = try makeSut()
        let tracker = SentryUIViewControllerPerformanceTracker(options: nil)
        // The test-only unswizzle keeps one original implementation per key, and the base class and
        // a subclass with a custom loadView share the loadView key. Without restoring the base
        // implementation here, stop would install the subclass' loadView on UIViewController.
        let baseLoadView = try XCTUnwrap(class_getInstanceMethod(UIViewController.self, loadViewSelector))
        let originalBaseLoadView = method_getImplementation(baseLoadView)
        defer {
            SentryUIViewControllerSwizzlingHelper.stop()
            method_setImplementation(baseLoadView, originalBaseLoadView)
        }
        SentryUIViewControllerSwizzlingHelper.swizzleUIViewController(withTracker: tracker)
        sut.viewControllerInitialized(CountingLeafViewController.self)
        let controller = CountingLeafViewController()

        // -- Act --
        controller.loadViewIfNeeded()

        // -- Assert --
        XCTAssertEqual(controller.loadViewCallCount, 1)
        XCTAssertEqual(controller.viewDidLoadCallCount, 1)
    }

    // MARK: - Helpers

    private func makeSut(configure: (Options) -> Void = { _ in }) throws -> SentryUIViewControllerSwizzling {
        let options = Options()
        // The test classes live in the test bundle, which must count as in-app to be swizzled.
        let imageName = try XCTUnwrap(class_getImageName(SentryUIViewControllerSwizzlingTests.self))
        options.add(inAppInclude: (String(cString: imageName) as NSString).lastPathComponent)
        configure(options)

        let container = SentryDependencyContainer.sharedInstance()
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        return SentryUIViewControllerSwizzling(
            options: options,
            dispatchQueue: dispatchQueue,
            objcRuntimeWrapper: container.objcRuntimeWrapper,
            subClassFinder: SentrySubClassFinder(
                dispatchQueue: dispatchQueue,
                objcRuntimeWrapper: container.objcRuntimeWrapper,
                swizzleClassNameExcludes: options.swizzleClassNameExcludes
            ),
            processInfoWrapper: container.processInfoWrapper,
            performanceTracker: SentryUIViewControllerPerformanceTracker(options: nil)
        )
    }

    private func implementation(of selector: Selector, in viewControllerClass: AnyClass) throws -> IMP {
        try XCTUnwrap(class_getMethodImplementation(viewControllerClass, selector))
    }
}

private class InheritedLoadViewBaseViewController: UIViewController {
    override func loadView() {
        view = UIView()
    }
}

private final class InheritedLoadViewLeafViewController: InheritedLoadViewBaseViewController {}

private class ChainRootViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
    }
}

private class ChainMiddleViewController: ChainRootViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
    }
}

private final class ChainLeafViewController: ChainMiddleViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
    }
}

private class ExcludedBaseViewController: UIViewController {
    override func loadView() {
        view = UIView()
    }
}

private final class IncludedLeafViewController: ExcludedBaseViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
    }
}

private final class UIKitParentLeafViewController: UIViewController {}

private class CountingBaseViewController: UIViewController {
    var loadViewCallCount = 0
    var viewDidLoadCallCount = 0

    override func loadView() {
        loadViewCallCount += 1
        view = UIView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        viewDidLoadCallCount += 1
    }
}

private final class CountingLeafViewController: CountingBaseViewController {}

#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
