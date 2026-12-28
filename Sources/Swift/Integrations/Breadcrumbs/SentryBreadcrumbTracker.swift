// swiftlint:disable missing_docs
internal import _SentryPrivate

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

#if (os(macOS) || targetEnvironment(macCatalyst)) && !SENTRY_NO_UI_FRAMEWORK
import Cocoa
#endif

@objc @_spi(Private) public final class SentryBreadcrumbTracker: NSObject {
    
    private static let swizzleSendActionKey = "SentryBreadcrumbTrackerSwizzleSendAction"
    // Use a static variable to hold a unique pointer for the swizzle key
    // Similar to Objective-C's `static const void *key = &key;` pattern
    private static var swizzleViewDidAppearKeyStorage: UInt8 = 0
    private static var swizzleViewDidAppearKey: UnsafeRawPointer = {
        return withUnsafePointer(to: &swizzleViewDidAppearKeyStorage) { UnsafeRawPointer($0) }
    }()
    
    private weak var delegate: SentryBreadcrumbDelegate?
    private let reportAccessibilityIdentifier: Bool
    
    // Store notification observer tokens for cleanup
    private var notificationObservers: [NSObjectProtocol] = []
    
    init(reportAccessibilityIdentifier: Bool) {
        self.reportAccessibilityIdentifier = reportAccessibilityIdentifier
        super.init()
    }
    
    deinit {
        SentryDependencyContainer.sharedInstance().reachability.remove(self)
    }
    
    @objc(startWithDelegate:)
    func start(with delegate: SentryBreadcrumbDelegate) {
        self.delegate = delegate
        addEnabledCrumb()
        trackApplicationNotifications()
        trackNetworkConnectivityChanges()
    }
    
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func startSwizzle() {
        swizzleSendAction()
        swizzleViewDidAppear()
    }
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    
    @objc
    func stop() {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        SentryDependencyContainer.sharedInstance().swizzleWrapper.removeSwizzleSendAction(forKey: Self.swizzleSendActionKey)
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        
        // Remove all notification observers
        let notificationCenter = NotificationCenter.default
        for observer in notificationObservers {
            notificationCenter.removeObserver(observer)
        }
        notificationObservers.removeAll()
        
        delegate = nil
        stopTrackNetworkConnectivityChanges()
    }
    
    private func trackApplicationNotifications() {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        trackApplicationNotificationsUIKit()
#elseif os(macOS) && !SENTRY_NO_UI_FRAMEWORK
        trackApplicationNotificationsMacOS()
#else // watchOS or other platforms
        SentrySDKLog.debug("NO UIKit, macOS and Catalyst -> [SentryBreadcrumbTracker trackApplicationNotifications] does nothing.")
#endif
    }
    
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private func trackApplicationNotificationsUIKit() {
        let notificationCenter = NotificationCenter.default
        
        // not available for macOS
        let memoryWarningObserver = notificationCenter.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            let crumb = Breadcrumb(level: .warning, category: Breadcrumb.Category.deviceEvent)
            crumb.type = "system"
            crumb.setData(value: "LOW_MEMORY", key: Breadcrumb.DataKey.DeviceEvent.action)
            crumb.message = "Low memory"
            self.delegate?.add(crumb)
        }
        notificationObservers.append(memoryWarningObserver)
        
        let willEnterForegroundObserver = notificationCenter.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.addBreadcrumb(type: "navigation", category: Breadcrumb.Category.appLifecycle, level: .info, dataKey: Breadcrumb.DataKey.AppLifecycle.state, dataValue: "foreground")
        }
        notificationObservers.append(willEnterForegroundObserver)
        
        let didBecomeActiveObserver = notificationCenter.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.addBreadcrumb(type: "navigation", category: Breadcrumb.Category.appLifecycle, level: .info, dataKey: Breadcrumb.DataKey.AppLifecycle.state, dataValue: "active")
        }
        notificationObservers.append(didBecomeActiveObserver)
        
        let willResignActiveObserver = notificationCenter.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.addBreadcrumb(type: "navigation", category: Breadcrumb.Category.appLifecycle, level: .info, dataKey: Breadcrumb.DataKey.AppLifecycle.state, dataValue: "inactive")
        }
        notificationObservers.append(willResignActiveObserver)
        
        let didEnterBackgroundObserver = notificationCenter.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.addBreadcrumb(type: "navigation", category: Breadcrumb.Category.appLifecycle, level: .info, dataKey: Breadcrumb.DataKey.AppLifecycle.state, dataValue: "background")
        }
        notificationObservers.append(didEnterBackgroundObserver)
    }
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    
#if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
    private func trackApplicationNotificationsMacOS() {
        let notificationCenter = NotificationCenter.default
        
        let didBecomeActiveObserver = notificationCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.addBreadcrumb(type: "navigation", category: Breadcrumb.Category.appLifecycle, level: .info, dataKey: Breadcrumb.DataKey.AppLifecycle.state, dataValue: "active")
        }
        notificationObservers.append(didBecomeActiveObserver)
        
        let willResignActiveObserver = notificationCenter.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.addBreadcrumb(type: "navigation", category: Breadcrumb.Category.appLifecycle, level: .info, dataKey: Breadcrumb.DataKey.AppLifecycle.state, dataValue: "inactive")
        }
        notificationObservers.append(willResignActiveObserver)
    }
#endif // os(macOS)
    
    private func trackNetworkConnectivityChanges() {
        SentryDependencyContainer.sharedInstance().reachability.add(self)
    }
    
    private func stopTrackNetworkConnectivityChanges() {
        SentryDependencyContainer.sharedInstance().reachability.remove(self)
    }
    
    private func addBreadcrumb(type: String, category: String, level: SentryLevel, dataKey: String, dataValue: String) {
        let crumb = Breadcrumb(level: level, category: category)
        crumb.type = type
        crumb.setData(value: dataValue, key: dataKey)
        delegate?.add(crumb)
    }
    
    private func addEnabledCrumb() {
        let crumb = Breadcrumb(level: .info, category: "started")
        crumb.type = "debug"
        crumb.message = "Breadcrumb Tracking"
        delegate?.add(crumb)
    }
    
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private static func avoidSender(_ sender: Any?, forTarget target: Any?, action: String) -> Bool {
        guard let sender = sender, let target = target else {
            return true
        }
        
        if let textField = sender as? UITextField {
            // This is required to avoid creating breadcrumbs for every key pressed in a text field.
            // Textfield may invoke many types of event, in order to check if is a
            // `UIControlEventEditingChanged` we need to compare the current action to all events
            // attached to the control. This may cause a false negative if the developer is using the
            // same action for different events, but this trade off is acceptable because using the same
            // action for `.editingChanged` and another event is not supposed to happen.
            let actions = textField.actions(forTarget: target, forControlEvent: .editingChanged)
            return actions?.contains(action) ?? false
        }
        return false
    }
    
    private func swizzleSendAction() {
        SentryDependencyContainer.sharedInstance().swizzleWrapper.swizzleSendAction(
            { [weak self] action, target, sender, event in
                guard let self = self else { return }
                
                if Self.avoidSender(sender, forTarget: target, action: action) {
                    return
                }
                
                var data: [String: Any]?
                if let event = event {
                    for touch in event.allTouches ?? [] {
                        if let view = touch.view,
                           touch.phase == .cancelled || touch.phase == .ended {
                            data = Self.extractData(from: view, includeAccessibilityIdentifier: self.reportAccessibilityIdentifier)
                        }
                    }
                }
                
                let crumb = Breadcrumb(level: .info, category: Breadcrumb.Category.touch, data: data ?? [:])
                crumb.type = "user"
                crumb.message = action
                self.delegate?.add(crumb)
            },
            forKey: Self.swizzleSendActionKey
        )
    }
    
    private func swizzleViewDidAppear() {
        SentrySwizzleWrapperHelper.swizzleViewDidAppear(
            { [weak self] viewController in
                guard let self = self else { return }
                
                let crumb = Breadcrumb(level: .info, category: Breadcrumb.Category.uiLifecycle, data: Self.fetchInfo(about: viewController))
                crumb.type = "navigation"
                self.delegate?.add(crumb)
            },
            forKey: Self.swizzleViewDidAppearKey
        )
    }
    
    @_spi(Private)
    public static func extractData(from view: UIView, includeAccessibilityIdentifier: Bool) -> [String: Any] {
        var result: [String: Any] = [Breadcrumb.DataKey.Touch.view: SwiftDescriptor.getSanitizedViewDescription(view)]

        if view.tag > 0 {
            result[Breadcrumb.DataKey.Touch.tag] = view.tag
        }

        if includeAccessibilityIdentifier,
           let identifier = view.accessibilityIdentifier,
           !identifier.isEmpty {
            result[Breadcrumb.DataKey.Touch.accessibilityIdentifier] = identifier
        }

        if let button = view as? UIButton,
           let title = button.currentTitle,
           !title.isEmpty {
            result[Breadcrumb.DataKey.Touch.title] = title
        }

        return result
    }

    private static func fetchInfo(about controller: UIViewController) -> [String: Any] {
        var info: [String: Any] = [:]
        
        info[Breadcrumb.DataKey.UILifecycle.screen] = SwiftDescriptor.getViewControllerClassName(controller)
        
        if let title = controller.navigationItem.title, !title.isEmpty {
            info[Breadcrumb.DataKey.UILifecycle.title] = controller.navigationItem.title
        } else if let title = controller.title, !title.isEmpty {
            info[Breadcrumb.DataKey.UILifecycle.title] = title
        }
        
        info[Breadcrumb.DataKey.UILifecycle.beingPresented] = controller.isBeingPresented ? "true" : "false"
        
        if let presentingViewController = controller.presentingViewController {
            info[Breadcrumb.DataKey.UILifecycle.presentingViewController] = SwiftDescriptor.getViewControllerClassName(presentingViewController)
        }
        
        if let parentViewController = controller.parent {
            info[Breadcrumb.DataKey.UILifecycle.parentViewController] = SwiftDescriptor.getViewControllerClassName(parentViewController)
        }
        
        if let window = controller.view?.window {
            info[Breadcrumb.DataKey.UILifecycle.window] = SwiftDescriptor.getSanitizedViewDescription(window)
            info[Breadcrumb.DataKey.UILifecycle.windowIsKeyWindow] = window.isKeyWindow ? "true" : "false"
            info[Breadcrumb.DataKey.UILifecycle.windowLevel] = String(describing: window.windowLevel.rawValue)
            info[Breadcrumb.DataKey.UILifecycle.isWindowRootViewController] = (window.rootViewController == controller) ? "true" : "false"
        }
        
        return info
    }
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
}

extension SentryBreadcrumbTracker: SentryReachabilityObserver {
    public func connectivityChanged(_ connected: Bool, typeDescription: String) {
        let crumb = Breadcrumb(level: .info, category: Breadcrumb.Category.deviceConnectivity)
        crumb.type = "connectivity"
        crumb.setData(value: typeDescription, key: Breadcrumb.DataKey.DeviceConnectivity.connectivity)
        delegate?.add(crumb)
    }
}
// swiftlint:enable missing_docs
