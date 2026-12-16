// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc(SentryObjCMetricKitOptions) public final class SentryObjCMetricKitOptions: NSObject {
    internal let wrapped: SentryMetricKitOptions

    internal init(_ wrapped: SentryMetricKitOptions) {
        self.wrapped = wrapped
    }

    #if canImport(MetricKit) && !os(tvOS)
    @objc public var enabledDiagnosticReports: SentryObjCMetricKitDiagnosticReport {
        get { SentryObjCMetricKitDiagnosticReportMapping.bits(for: wrapped.enabledDiagnosticReports) }
        set { wrapped.enabledDiagnosticReports = SentryObjCMetricKitDiagnosticReportMapping.reports(for: newValue) }
    }

    @objc public var enabledMetricReports: SentryObjCMetricKitMetricReport {
        get { SentryObjCMetricKitMetricReportMapping.bits(for: wrapped.enabledMetricReports) }
        set { wrapped.enabledMetricReports = SentryObjCMetricKitMetricReportMapping.reports(for: newValue) }
    }
    #endif // canImport(MetricKit) && !os(tvOS)
}
// swiftlint:enable missing_docs
