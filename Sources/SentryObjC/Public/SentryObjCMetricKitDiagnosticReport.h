#import <Foundation/Foundation.h>

#if __has_include(<MetricKit/MetricKit.h>) && !TARGET_OS_TV

/// The MetricKit diagnostic reports the SDK can capture as events.
typedef NS_OPTIONS(NSUInteger, SentryObjCMetricKitDiagnosticReport) {
    /// No diagnostic report. Disables the MetricKit integration.
    SentryObjCMetricKitDiagnosticReportNone = 0,
    /// A crash of the app, reported by @c MXCrashDiagnostic.
    /// @note The SDK's crash handler already reports crashes. A crash diagnostic of a run the crash
    /// handler reported isn't sent again, so this report adds the crashes the crash handler missed.
    /// While it is enabled, a watchdog termination event is held for up to 30 seconds to merge it
    /// with the diagnostic of the same run.
    SentryObjCMetricKitDiagnosticReportCrash = 1 << 0,
    /// A hang of the main thread, reported by @c MXHangDiagnostic.
    SentryObjCMetricKitDiagnosticReportHang = 1 << 1,
    /// A CPU usage exception, reported by @c MXCPUExceptionDiagnostic.
    SentryObjCMetricKitDiagnosticReportCPUException = 1 << 2,
    /// A disk write exception, reported by @c MXDiskWriteExceptionDiagnostic.
    SentryObjCMetricKitDiagnosticReportDiskWriteException = 1 << 3,
    /// A slow app launch, reported by @c MXAppLaunchDiagnostic.
    /// @note MetricKit reports app launch diagnostics on iOS 16 and later, on visionOS 26 and
    /// earlier, and on macOS 27 and later.
    SentryObjCMetricKitDiagnosticReportAppLaunch = 1 << 4,
    /// A termination of the app or an extension for exceeding its memory limit, reported by
    /// @c MemoryExceptionDiagnostic.
    /// @note MetricKit only reports memory exception diagnostics on iOS 27 and later.
    /// @warning The SDK's watchdog termination tracking already reports out-of-memory
    /// terminations. Enabling this report sends the terminations MetricKit reports in addition, so
    /// the same termination can show up twice.
    SentryObjCMetricKitDiagnosticReportMemoryException = 1 << 5,
};

#endif // __has_include(<MetricKit/MetricKit.h>) && !TARGET_OS_TV
