internal import _SentryPrivate
import Foundation

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

/// Ends the session left on disk by the previous app run when that run ended fatally.
///
/// A crash or watchdog termination ends the session as crashed. When app hang tracking is available
/// and enabled, a fatal app hang ends it as abnormal. The ended session is stored in a dedicated
/// location so the first fatal event can attach it. A session from a run that ended without a fatal
/// is intentionally left untouched here: `SessionTracker.endCachedSession` hands it to
/// `SentryHub.closeCachedSession(withTimestamp:)`,
/// which ends it normally or abnormally, deletes it, and captures it.
final class PreviousRunSessionFinalizer {

    private let crashedLastLaunch: Bool
    private let activeDurationSinceLastCrash: TimeInterval
    private let fileManager: SentryFileManager
    private let dateProvider: SentryCurrentDateProvider

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private let watchdogTerminationLogic: SentryWatchdogTerminationLogic?
    private let appHangTrackingEnabled: Bool
    #endif

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    init(
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval,
        watchdogTerminationLogic: SentryWatchdogTerminationLogic?,
        appHangTrackingEnabled: Bool,
        fileManager: SentryFileManager,
        dateProvider: SentryCurrentDateProvider
    ) {
        self.crashedLastLaunch = crashedLastLaunch
        self.activeDurationSinceLastCrash = activeDurationSinceLastCrash
        self.watchdogTerminationLogic = watchdogTerminationLogic
        self.appHangTrackingEnabled = appHangTrackingEnabled
        self.fileManager = fileManager
        self.dateProvider = dateProvider
    }
    #else
    init(
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval,
        fileManager: SentryFileManager,
        dateProvider: SentryCurrentDateProvider
    ) {
        self.crashedLastLaunch = crashedLastLaunch
        self.activeDurationSinceLastCrash = activeDurationSinceLastCrash
        self.fileManager = fileManager
        self.dateProvider = dateProvider
    }
    #endif

    func finalizeIfNeeded() {
        guard let session = fileManager.readCurrentSession() else {
            SentrySDKLog.debug("No current session found to end.")
            return
        }

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        let shouldEndAsCrashed = crashedLastLaunch || watchdogTerminationLogic?.isWatchdogTermination() == true
        #else
        let shouldEndAsCrashed = crashedLastLaunch
        #endif

        if shouldEndAsCrashed {
            let crashTimestamp = dateProvider.date()
                .addingTimeInterval(-activeDurationSinceLastCrash)

            session.endCrashed(withTimestamp: crashTimestamp)
            fileManager.storeCrashedSession(session)
            fileManager.deleteCurrentSession()
            return
        }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        guard fileManager.appHangEventExists() else {
            SentrySDKLog.debug("No app hang event found. Won't end current session.")
            return
        }

        // Only the app hang tracking integration captures the app hang event and sends the
        // abnormal session with it. The integration never installs when app hang tracking is
        // disabled or in an extension where the SDK disables it. Then nothing captures the event,
        // and it would end the session of every later run as abnormal without sending it. An
        // abnormal session that an earlier run stored this way is deleted too, so a later fatal app
        // hang can't send it. When the integration only skips this run because a debugger is
        // attached, a later run captures the event, so it is kept.
        guard appHangTrackingEnabled else {
            SentrySDKLog.debug("App hang tracking is disabled. Deleting the app hang event and abnormal session of a previous run.")
            fileManager.deleteAppHangEvent()
            fileManager.deleteAbnormalSession()
            return
        }

        guard let appHangEvent = fileManager.readAppHangEvent() else {
            SentrySDKLog.warning("App hang event deleted between check and read. Cannot end current session.")
            return
        }

        session.endAbnormal(withTimestamp: appHangEvent.timestamp ?? Date())
        fileManager.storeAbnormalSession(session)
        fileManager.deleteCurrentSession()
#endif
    }
}
