#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import SentryTestUtils
import XCTest

#if os(iOS) || os(macOS) || os(visionOS)

import MetricKit

class TestMXDiagnosticPayload: MXDiagnosticPayload {
    struct Override {
        var crashDiagnostics: [MXCrashDiagnostic]?
        var cpuDiagnostic: [MXCPUExceptionDiagnostic]?
        var diskWriteDiagnostic: [MXDiskWriteExceptionDiagnostic]?
        var hangDiagnostic: [MXHangDiagnostic]?
        // MXAppLaunchDiagnostic needs iOS 16, which is newer than the test deployment target.
        var appLaunchDiagnostics: [MXDiagnostic]?
        
        var timeStampBegin = SentryDependencyContainer.sharedInstance().dateProvider.date()
    }
    
    var overrides = Override()
    
    override var crashDiagnostics: [MXCrashDiagnostic]? {
        return overrides.crashDiagnostics
    }
    
    override var cpuExceptionDiagnostics: [MXCPUExceptionDiagnostic]? {
        return overrides.cpuDiagnostic
    }
    
    override var diskWriteExceptionDiagnostics: [MXDiskWriteExceptionDiagnostic]? {
        return overrides.diskWriteDiagnostic
    }
    
    override var hangDiagnostics: [MXHangDiagnostic]? {
        return overrides.hangDiagnostic
    }

#if os(iOS) || os(visionOS)
    @available(iOS 16.0, *)
    override var appLaunchDiagnostics: [MXAppLaunchDiagnostic]? {
        return overrides.appLaunchDiagnostics as? [MXAppLaunchDiagnostic]
    }
#endif // os(iOS) || os(visionOS)
    
    override var timeStampBegin: Date {
        return overrides.timeStampBegin
    }
}

#endif
