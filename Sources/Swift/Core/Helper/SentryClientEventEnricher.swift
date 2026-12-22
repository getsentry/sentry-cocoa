// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Applies the data the client adds to an event while preparing it: SDK info, the fallback user ID,
/// and the culture, device and app contexts.
@objc @_spi(Private) public final class SentryClientEventEnricher: NSObject {

    @objc public static func setSdk(on event: Event, options: Options) {
        guard event.sdk == nil else {
            return
        }

        event.sdk = SentrySdkInfo(withOptions: options).serialize()
    }

    @objc public static func setUserIdIfNoUserSet(on event: Event, options: Options) {
        guard options.dataCollection.userInfo else {
            return
        }

        if let user = event.user {
            // Keep the installation ID fallback when only other user fields are provided, as on
            // Android.
            if user.userId?.isEmpty ?? true {
                user.userId = SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath)
            }
        } else {
            let user = User()
            user.userId = SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath)
            event.user = user
        }
    }

    @objc public static func isWatchdogTermination(_ event: Event, isFatalEvent: Bool) -> Bool {
        guard isFatalEvent else {
            return false
        }

        guard let exceptions = event.exceptions, exceptions.count == 1, let mechanism = exceptions.first?.mechanism else {
            return false
        }

        return mechanism.type == SentryWatchdogTerminationConstants.MechanismType
    }

    @objc public static func applyCultureContext(to event: Event, locale: Locale, timezone: TimeZone) {
        let locale = locale as NSLocale
        modifyContext(of: event, key: "culture") { culture in
            culture["calendar"] = locale.localizedString(forCalendarIdentifier: locale.calendarIdentifier)
            culture["display_name"] = locale.localizedString(forLocaleIdentifier: locale.localeIdentifier)
            culture["locale"] = locale.localeIdentifier
            culture["is_24_hour_format"] = SentryLocale.timeIs24HourFormat()
            culture["timezone"] = timezone.identifier
        }
    }

    @objc public static func applyExtraDeviceContext(to event: Event) {
        let extraContext = SentryDependencyContainer.sharedInstance().extraContextProvider.getExtraContext()

        for key in [SENTRY_CONTEXT_DEVICE_KEY, SENTRY_CONTEXT_APP_KEY] {
            modifyContext(of: event, key: key) { context in
                if let extra = extraContext[key] as? [String: Any] {
                    context.merge(extra) { _, new in new }
                }
            }
        }
    }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    @objc public static func applyCurrentViewNames(to event: Event, scope: Scope) {
        modifyContext(of: event, key: SENTRY_CONTEXT_APP_KEY) { app in
            if let transaction = event as? Transaction {
                if let viewNames = transaction.viewNames, !viewNames.isEmpty {
                    app["view_names"] = viewNames
                }
            } else if let currentScreen = scope.currentScreen {
                app["view_names"] = [currentScreen]
            } else {
                app["view_names"] = SentryDependencyContainer.sharedInstance().application()?.relevantViewControllersNames()
            }
        }
    }
#endif

    /// Removes the mutable device and app properties, which don't describe the state at the time of
    /// an event from a process that has already ended.
    @objc public static func removeExtraDeviceContext(from event: Event) {
        modifyContext(of: event, key: SENTRY_CONTEXT_DEVICE_KEY) { device in
            for key in [SentryDeviceContextFreeMemoryKey, "orientation", "charging", "battery_level", "thermal_state", "hinge_status"] {
                device.removeValue(forKey: key)
            }
        }

        modifyContext(of: event, key: SENTRY_CONTEXT_APP_KEY) { app in
            app.removeValue(forKey: SentryDeviceContextAppMemoryKey)
        }
    }

    private static func modifyContext(of event: Event, key: String, _ modify: (inout [String: Any]) -> Void) {
        guard var context = event.context, !context.isEmpty else {
            return
        }

        var dict = context[key] as? [String: Any] ?? [:]
        modify(&dict)
        context[key] = dict
        event.context = context
    }
}
// swiftlint:enable missing_docs
