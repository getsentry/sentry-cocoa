import Darwin
import Foundation
import Sentry

/// Uses the SDK the way a hybrid SDK such as Kotlin Multiplatform does.
enum CrashE2EHybridSDK {
    static func configureBeforeStartIfNeeded() {
        switch CrashE2ERuntime.configuration.scenario {
        case .hybridFatalException, .hybridCPPReportingDisabled:
            SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = false
        default:
            return
        }
    }

    /// Reports an exception that carries the stack of an earlier call chain, and then ends the
    /// process like Kotlin/Native does for an unhandled exception.
    static func reportFatalExceptionAndAbort() -> Never {
        // The macOS app is a command line tool, so automatic session tracking may not start one.
        SentrySDK.startSession()

        let returnAddresses = hybridExceptionOrigin()
        writeReturnAddressesMarker(returnAddresses)
        let exception = HybridRuntimeException(
            reason: "Crash E2E hybrid SDK exception",
            returnAddresses: returnAddresses
        )

        let accepted = SentrySDK.internal.crash.reportFatalException(exception)
        NSLog("CrashE2E - reportFatalException returned \(accepted)")
        Darwin.abort()
    }

    // These two frames have returned when the exception is reported, so they can only reach the
    // event through the return addresses of the exception.
    @inline(never)
    private static func hybridExceptionOrigin() -> [NSNumber] {
        let returnAddresses = hybridExceptionThrowSite()
        return returnAddresses
    }

    @inline(never)
    private static func hybridExceptionThrowSite() -> [NSNumber] {
        let returnAddresses = Thread.callStackReturnAddresses
        return returnAddresses
    }

    private static func writeReturnAddressesMarker(_ returnAddresses: [NSNumber]) {
        do {
            let markerURL = try CrashE2ERuntime.cacheMarkerURL(named: "crash-e2e-hybrid-return-addresses.json")
            let marker = returnAddresses.map { String(format: "0x%016llx", $0.uint64Value) }
            try JSONSerialization.data(withJSONObject: marker).write(to: markerURL, options: [.atomic])
        } catch {
            NSLog("CrashE2E - failed to write return addresses marker: \(error)")
            Darwin.abort()
        }
    }
}

private final class HybridRuntimeException: NSException {
    private let returnAddresses: [NSNumber]

    init(reason: String, returnAddresses: [NSNumber]) {
        self.returnAddresses = returnAddresses
        super.init(name: NSExceptionName("CrashE2EHybridException"), reason: reason, userInfo: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var callStackReturnAddresses: [NSNumber] { returnAddresses }
}
