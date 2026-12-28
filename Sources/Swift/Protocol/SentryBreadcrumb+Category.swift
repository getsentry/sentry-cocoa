extension Breadcrumb {
    /// Values the SDK uses in ``Breadcrumb/category`` for the breadcrumbs it creates automatically.
    ///
    /// Use these constants instead of string literals to filter breadcrumbs in `beforeBreadcrumb`.
    /// The list is not exhaustive: your app and hybrid SDKs can add breadcrumbs with any category.
    ///
    /// ```swift
    /// options.beforeBreadcrumb = { breadcrumb, _ in
    ///     breadcrumb.category == Breadcrumb.Category.uiLifecycle ? nil : breadcrumb
    /// }
    /// ```
    ///
    /// See ``Breadcrumb/DataKey`` for the data each category contains.
    public enum Category {
        /// A network request.
        public static let http = "http"
        /// A user interaction with a control.
        public static let touch = "touch"
        /// A view controller that appeared.
        public static let uiLifecycle = "ui.lifecycle"
        /// A change of the app state, such as moving to the background.
        public static let appLifecycle = "app.lifecycle"
        /// A change of the network connection.
        public static let deviceConnectivity = "device.connectivity"
        /// A change of the device orientation.
        public static let deviceOrientation = "device.orientation"
        /// A system event, such as a battery, time zone, or keyboard change.
        public static let deviceEvent = "device.event"
    }
}
