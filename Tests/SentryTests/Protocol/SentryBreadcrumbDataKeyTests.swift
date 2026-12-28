import Sentry
import XCTest

/// Imports `Sentry` without `@testable`, so this only compiles while the keys are public.
final class SentryBreadcrumbDataKeyTests: XCTestCase {

    // The keys are part of the payload sent to Sentry, so changing a value is a breaking change.

    func testHTTPKeys_shouldMatchPayloadKeys() {
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.url, "url")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.method, "method")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.query, "http.query")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.fragment, "http.fragment")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.requestStart, "request_start")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.requestBodySize, "request_body_size")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.responseBodySize, "response_body_size")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.statusCode, "status_code")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.reason, "reason")
        XCTAssertEqual(Breadcrumb.DataKey.HTTP.graphQLOperationName, "graphql_operation_name")
    }

    func testTouchKeys_shouldMatchPayloadKeys() {
        XCTAssertEqual(Breadcrumb.DataKey.Touch.view, "view")
        XCTAssertEqual(Breadcrumb.DataKey.Touch.tag, "tag")
        XCTAssertEqual(Breadcrumb.DataKey.Touch.accessibilityIdentifier, "accessibilityIdentifier")
        XCTAssertEqual(Breadcrumb.DataKey.Touch.title, "title")
    }

    func testUILifecycleKeys_shouldMatchPayloadKeys() {
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.screen, "screen")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.title, "title")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.beingPresented, "beingPresented")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.presentingViewController, "presentingViewController")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.parentViewController, "parentViewController")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.window, "window")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.windowIsKeyWindow, "window_isKeyWindow")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.windowLevel, "window_windowLevel")
        XCTAssertEqual(Breadcrumb.DataKey.UILifecycle.isWindowRootViewController, "is_window_rootViewController")
    }

    func testAppAndDeviceKeys_shouldMatchPayloadKeys() {
        XCTAssertEqual(Breadcrumb.DataKey.AppLifecycle.state, "state")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceConnectivity.connectivity, "connectivity")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceOrientation.position, "position")
    }

    func testDeviceEventKeys_shouldMatchPayloadKeys() {
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.action, "action")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.batteryLevel, "level")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.batteryPlugged, "plugged")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.currentSecondsFromGMT, "current_seconds_from_gmt")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.previousSecondsFromGMT, "previous_seconds_from_gmt")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.hingeDirection, "direction")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.hingeStatus, "status")
        XCTAssertEqual(Breadcrumb.DataKey.DeviceEvent.hingePreviousStatus, "previous_status")
    }

    func testBeforeBreadcrumb_whenRemovingQueryWithKey_shouldOnlyRemoveQuery() throws {
        // -- Arrange --
        let options = Options()
        options.beforeBreadcrumb = { breadcrumb, _ in
            breadcrumb.setData(value: nil, key: Breadcrumb.DataKey.HTTP.query)
            return breadcrumb
        }
        let breadcrumb = Breadcrumb(level: .info, category: "http")
        breadcrumb.setData(value: "https://sentry.io", key: "url")
        breadcrumb.setData(value: "token=secret", key: "http.query")

        // -- Act --
        let result = try XCTUnwrap(options.beforeBreadcrumb?(breadcrumb, Hint()))

        // -- Assert --
        XCTAssertEqual(result.data as? [String: String], ["url": "https://sentry.io"])
    }
}
