internal import _SentryPrivate
import Foundation

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

/// Ends the session left on disk by the previous app run when that run ended fatally.
///
/// A crash or watchdog termination ends the session as crashed. When app hang tracking is available,
/// a fatal app hang ends it as abnormal. The ended session is stored in a dedicated location so the
/// first fatal event can attach it. A session from a run that ended without a fatal is intentionally
/// left untouched here: `SessionTracker.endCachedSession` hands it to
/// `SentryHub.closeCachedSession(withTimestamp:)`,
/// which ends it normally or abnormally, deletes it, and captures it.
final class PreviousRunSessionFinalizer {

    private let crashedLastLaunch: Bool
    private let activeDurationSinceLastCrash: TimeInterval
    private let fileManager: SentryFileManager
    private let dateProvider: SentryCurrentDateProvider

    enum HangEvidence {
        case legacy
        case v3(fatalAt: Date?)
    }

    private let hangEvidence: HangEvidence

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private let watchdogTerminationLogic: SentryWatchdogTerminationLogic?

    init(
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval,
        watchdogTerminationLogic: SentryWatchdogTerminationLogic?,
        hangEvidence: HangEvidence,
        fileManager: SentryFileManager,
        dateProvider: SentryCurrentDateProvider
    ) {
        self.crashedLastLaunch = crashedLastLaunch
        self.activeDurationSinceLastCrash = activeDurationSinceLastCrash
        self.watchdogTerminationLogic = watchdogTerminationLogic
        self.hangEvidence = hangEvidence
        self.fileManager = fileManager
        self.dateProvider = dateProvider
    }
    #else
    init(
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval,
        hangEvidence: HangEvidence = .legacy,
        fileManager: SentryFileManager,
        dateProvider: SentryCurrentDateProvider
    ) {
        self.crashedLastLaunch = crashedLastLaunch
        self.activeDurationSinceLastCrash = activeDurationSinceLastCrash
        self.hangEvidence = hangEvidence
        self.fileManager = fileManager
        self.dateProvider = dateProvider
    }
    #endif

    func finalizeIfNeeded() {
        guard let session = fileManager.readCurrentSession() else {
            SentrySDKLog.debug("No current session found to end.")
            return
        }

        if !crashedLastLaunch, case .v3(let fatalAt?) = hangEvidence {
            session.abnormalMechanism = "anr_foreground"
            endAbnormal(session, at: max(session.started, fatalAt))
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
        // V3 never consumes the legacy event file, which may belong to an earlier run.
        guard case .legacy = hangEvidence else { return }
        guard fileManager.appHangEventExists() else {
            SentrySDKLog.debug("No app hang event found. Won't end current session.")
            return
        }

        guard let appHangEvent = fileManager.readAppHangEvent() else {
            SentrySDKLog.warning("App hang event deleted between check and read. Cannot end current session.")
            return
        }

        endAbnormal(session, at: appHangEvent.timestamp ?? Date())
#endif
    }

    private func endAbnormal(_ session: SentrySession, at timestamp: Date) {
        session.endAbnormal(withTimestamp: timestamp)
        fileManager.storeAbnormalSession(session)
        fileManager.deleteCurrentSession()
    }
}
