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
        guard var context = event.context, !context.isEmpty else {
            return
        }

        let locale = locale as NSLocale
        var culture = context.culture ?? Contexts.Culture()
        culture.calendar = locale.localizedString(forCalendarIdentifier: locale.calendarIdentifier)
        culture.displayName = locale.localizedString(forLocaleIdentifier: locale.localeIdentifier)
        culture.locale = locale.localeIdentifier
        culture.is24HourFormat = SentryLocale.timeIs24HourFormat()
        culture.timezone = timezone.identifier
        context.culture = culture
        event.context = context
    }

    @objc public static func applyExtraDeviceContext(to event: Event) {
        guard var context = event.context, !context.isEmpty else {
            return
        }

        SentryDependencyContainer.sharedInstance().extraContextProvider.applyExtraContext(to: &context)
        event.context = context
    }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    @objc public static func applyCurrentViewNames(to event: Event, scope: Scope) {
        guard var context = event.context, !context.isEmpty else {
            return
        }

        var app = context.app ?? Contexts.App()
        if let transaction = event as? Transaction {
            if let viewNames = transaction.viewNames, !viewNames.isEmpty {
                app.viewNames = viewNames
            }
        } else if let currentScreen = scope.currentScreen {
            app.viewNames = [currentScreen]
        } else {
            app.viewNames = SentryDependencyContainer.sharedInstance().application()?.relevantViewControllersNames()
        }
        context.app = app
        event.context = context
    }
#endif

    /// Removes the mutable device and app properties, which don't describe the state at the time of
    /// an event from a process that has already ended.
    @objc public static func removeExtraDeviceContext(from event: Event) {
        event.context?.device?.freeMemory = nil
        event.context?.device?.orientation = nil
        event.context?.device?.isCharging = nil
        event.context?.device?.batteryLevel = nil
        event.context?.device?.thermalState = nil
        event.context?.device?.hingeStatus = nil
        event.context?.app?.memory = nil
    }
}
// swiftlint:enable missing_docs
