extension Breadcrumb {
    /// Keys the SDK uses in ``Breadcrumb/data`` for the breadcrumbs it creates automatically.
    ///
    /// Use these constants instead of string literals to read, modify, or remove values in
    /// `beforeBreadcrumb`. The keys are grouped by the kind of breadcrumb they appear in. Not every
    /// breadcrumb contains all keys of its group.
    ///
    /// ```swift
    /// options.beforeBreadcrumb = { breadcrumb, _ in
    ///     if breadcrumb.category == Breadcrumb.Category.http {
    ///         breadcrumb.setData(value: nil, key: Breadcrumb.DataKey.HTTP.query)
    ///     }
    ///     return breadcrumb
    /// }
    /// ```
    public enum DataKey {
        /// Keys for network request breadcrumbs with the category `http`.
        public enum HTTP {
            /// The sanitized request URL, without query and fragment, as a `String`.
            public static let url = "url"
            /// The HTTP request method as a `String`.
            public static let method = "method"
            /// The query of the request URL as a `String`.
            public static let query = "http.query"
            /// The fragment of the request URL as a `String`.
            public static let fragment = "http.fragment"
            /// The start time of the request as a `Date`.
            public static let requestStart = "request_start"
            /// The number of request body bytes sent.
            public static let requestBodySize = "request_body_size"
            /// The number of response body bytes received.
            public static let responseBodySize = "response_body_size"
            /// The HTTP response status code. Missing when there was no response.
            public static let statusCode = "status_code"
            /// The localized description of the status code as a `String`.
            public static let reason = "reason"
            /// The GraphQL operation name as a `String`. Requires `enableGraphQLOperationTracking`.
            public static let graphQLOperationName = "graphql_operation_name"
        }

        /// Keys for user interaction breadcrumbs with the category `touch`.
        public enum Touch {
            /// The description of the touched view as a `String`.
            public static let view = "view"
            /// The tag of the touched view. Only present when greater than zero.
            public static let tag = "tag"
            /// The accessibility identifier of the touched view as a `String`.
            public static let accessibilityIdentifier = "accessibilityIdentifier"
            /// The current title of the touched button as a `String`.
            public static let title = "title"
        }

        /// Keys for view controller breadcrumbs with the category `ui.lifecycle`.
        ///
        /// Boolean values are the strings `"true"` and `"false"`.
        public enum UILifecycle {
            /// The class name of the view controller as a `String`.
            public static let screen = "screen"
            /// The title of the view controller as a `String`.
            public static let title = "title"
            /// Whether the view controller is being presented.
            public static let beingPresented = "beingPresented"
            /// The class name of the presenting view controller as a `String`.
            public static let presentingViewController = "presentingViewController"
            /// The class name of the parent view controller as a `String`.
            public static let parentViewController = "parentViewController"
            /// The description of the window containing the view controller as a `String`.
            public static let window = "window"
            /// Whether the window is the key window.
            public static let windowIsKeyWindow = "window_isKeyWindow"
            /// The level of the window as a `String`.
            public static let windowLevel = "window_windowLevel"
            /// Whether the view controller is the root view controller of the window.
            public static let isWindowRootViewController = "is_window_rootViewController"
        }

        /// Keys for app state breadcrumbs with the category `app.lifecycle`.
        public enum AppLifecycle {
            /// The new app state as a `String`, such as `"foreground"` or `"background"`.
            public static let state = "state"
        }

        /// Keys for network connectivity breadcrumbs with the category `device.connectivity`.
        public enum DeviceConnectivity {
            /// The new connection type as a `String`.
            public static let connectivity = "connectivity"
        }

        /// Keys for orientation breadcrumbs with the category `device.orientation`.
        public enum DeviceOrientation {
            /// The new orientation as a `String`, either `"portrait"` or `"landscape"`.
            public static let position = "position"
        }

        /// Keys for system event breadcrumbs with the category `device.event`.
        public enum DeviceEvent {
            /// The name of the system event as a `String`. Defines which other keys are present.
            public static let action = "action"
            /// The battery level in percent. Missing when the level is unknown.
            public static let batteryLevel = "level"
            /// Whether the device is plugged in as a `Bool`.
            public static let batteryPlugged = "plugged"
            /// The current time zone offset in seconds from GMT.
            public static let currentSecondsFromGMT = "current_seconds_from_gmt"
            /// The previous time zone offset in seconds from GMT.
            public static let previousSecondsFromGMT = "previous_seconds_from_gmt"
            /// The direction the hinge moved as a `String`, either `"opening"` or `"closing"`.
            public static let hingeDirection = "direction"
            /// The current status of the hinge as a `String`.
            public static let hingeStatus = "status"
            /// The status of the hinge at the previous breadcrumb as a `String`.
            public static let hingePreviousStatus = "previous_status"
        }
    }
}
