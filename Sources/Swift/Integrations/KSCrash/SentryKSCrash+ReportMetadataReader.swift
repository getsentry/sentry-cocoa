#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
@_implementationOnly import KSCrashRecordingCore
#else
internal import _SentryPrivate
internal import KSCrashRecordingCore
#endif
import Foundation

extension SentryKSCrash {
    struct ReportMetadataReader {
        private let reportsPath: URL
        private let appName: String
        private let runSidecarsPath: URL
        private let readSystemContext: (String) -> [AnyHashable: Any]?
        private var startTimes: [String: Date?] = [:]

        init(
            reportsPath: URL,
            appName: String,
            runSidecarsPath: URL,
            readSystemContext: @escaping (String) -> [AnyHashable: Any]?
        ) {
            self.reportsPath = reportsPath
            self.appName = appName
            self.runSidecarsPath = runSidecarsPath
            self.readSystemContext = readSystemContext
        }

        /// Returns nil when the report cannot be prioritized using its header and sidecar.
        mutating func isStartupCrash(reportID: Int64) -> Bool? {
            var metadata = SentryKSCrashReportMetadata()
            guard sentrykscrash_readReportMetadata(reportsPath.path, appName, reportID, &metadata) else {
                return nil
            }

            let runID = withUnsafeBytes(of: metadata.runID) { String(decoding: $0.dropLast(), as: UTF8.self) }
            guard let start = startTime(runID: runID) else {
                return nil
            }
            return ReportFilterCore.isStartupCrash(
                crashDate: Date(timeIntervalSince1970: metadata.timestamp),
                initializationDate: start
            )
        }

        private mutating func startTime(runID: String) -> Date? {
            // A missing or unreadable sidecar only needs one lookup per run, too.
            if let cached = startTimes[runID] {
                return cached
            }
            // KSCrash uses the embedded System data when delivering a finalized report.
            // Startup classification uses the sidecar's start time and assumes it matches
            // the embedded value. If we can't read that timestamp, the caller falls back
            // to the full report.
            let systemSidecarPath = runSidecarsPath
                .appendingPathComponent(runID)
                .appendingPathComponent("System.ksscr")
            let start = readSystemContext(systemSidecarPath.path)
                .flatMap(ReportFilterCore.crashHandlerInitializationDate(from:))
            startTimes.updateValue(start, forKey: runID)
            return start
        }

        static func stitchSystemSidecar(at path: String) -> [AnyHashable: Any]? {
            guard let monitor = kscm_getMonitor("System")?.pointee,
                  let stitch = monitor.createStitchedReport else {
                return nil
            }
            // Give KSCrash a minimal dictionary so it can decode just the System sidecar.
            let report = NSDictionary() as CFDictionary
            let stitched = path.withCString { stitch(report, $0, KSCrashSidecarScopeRun, monitor.context) }
            let context = stitched?.takeRetainedValue() as NSDictionary?
            return context?["system"] as? [AnyHashable: Any]
        }
    }
}
