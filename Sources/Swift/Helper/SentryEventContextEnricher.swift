import Foundation

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

/// Enriches the event context by adding app state information.
@_spi(Private) public protocol SentryEventContextEnricher: AnyObject {
    /// Enriches the event contexts with app state fields (in_foreground and is_active).
    /// - Parameter contexts: The current event contexts.
    /// - Returns: The enriched contexts with app state information added.
    func enrichWithAppState(_ contexts: Contexts) -> Contexts
}

/// Default implementation of event context enrichment.
/// On UIKit platforms, adds in_foreground and is_active fields to the app context based on UIApplicationState.
/// On other platforms, returns the context unchanged.
class SentryDefaultEventContextEnricher: SentryEventContextEnricher {

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private let applicationStateProvider: () -> UIApplication.State?

    init(applicationStateProvider: @escaping () -> UIApplication.State?) {
        self.applicationStateProvider = applicationStateProvider
    }

    func enrichWithAppState(_ contexts: Contexts) -> Contexts {
        // Get application state
        guard let appState = applicationStateProvider() else {
            SentrySDKLog.warning("Failed to retrieve application state. Can't enrich event app context with in_foreground and is_active fields.")
            return contexts
        }

        // Check if app context exists but is invalid type
        if contexts[Contexts.Name.app.rawValue] != nil && contexts.app == nil {
            SentrySDKLog.warning("Event context contains app context with invalid type. Won't enrich app context.")
            return contexts
        }

        // Add missing app state fields. If they are set, we don't overwrite them.
        var app = contexts.app ?? Contexts.App()
        if app.isInForeground == nil {
            app.isInForeground = appState != .background
        }
        if app.isActive == nil {
            app.isActive = appState == .active
        }

        var enriched = contexts
        enriched.app = app
        return enriched
    }
#else
    init() {
    }

    func enrichWithAppState(_ contexts: Contexts) -> Contexts {
        // No-op on non-UIKit platforms
        return contexts
    }
#endif
}
