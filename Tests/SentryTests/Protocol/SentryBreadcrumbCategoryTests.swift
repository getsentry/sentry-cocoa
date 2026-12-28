import Sentry
import XCTest

/// Imports `Sentry` without `@testable`, so this only compiles while the categories are public.
final class SentryBreadcrumbCategoryTests: XCTestCase {

    // The categories are part of the payload sent to Sentry, so changing a value is a breaking change.

    func testCategories_shouldMatchPayloadValues() {
        XCTAssertEqual(Breadcrumb.Category.http, "http")
        XCTAssertEqual(Breadcrumb.Category.touch, "touch")
        XCTAssertEqual(Breadcrumb.Category.uiLifecycle, "ui.lifecycle")
        XCTAssertEqual(Breadcrumb.Category.appLifecycle, "app.lifecycle")
        XCTAssertEqual(Breadcrumb.Category.deviceConnectivity, "device.connectivity")
        XCTAssertEqual(Breadcrumb.Category.deviceOrientation, "device.orientation")
        XCTAssertEqual(Breadcrumb.Category.deviceEvent, "device.event")
    }

    func testBeforeBreadcrumb_whenFilteringByCategory_shouldOnlyDropMatchingBreadcrumbs() {
        // -- Arrange --
        let options = Options()
        options.beforeBreadcrumb = { breadcrumb, _ in
            breadcrumb.category == Breadcrumb.Category.uiLifecycle ? nil : breadcrumb
        }

        // -- Act --
        let dropped = options.beforeBreadcrumb?(Breadcrumb(level: .info, category: "ui.lifecycle"), Hint())
        let kept = options.beforeBreadcrumb?(Breadcrumb(level: .info, category: "http"), Hint())

        // -- Assert --
        XCTAssertNil(dropped)
        XCTAssertEqual(kept?.category, "http")
    }
}
