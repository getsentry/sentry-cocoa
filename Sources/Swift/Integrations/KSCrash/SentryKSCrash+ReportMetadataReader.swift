internal import _SentryPrivate
import Foundation

extension SentryKSCrash {
    struct ReportMetadataReader {
        private let reportsPath: String
        private let appName: String
        private let runSidecarsPath: String
        private var startTimes: [String: Date?] = [:]

        init(reportsPath: String, appName: String, runSidecarsPath: String) {
            self.reportsPath = reportsPath
            self.appName = appName
            self.runSidecarsPath = runSidecarsPath
        }

        /// Returns nil when the report needs the full KSCrash reader to classify it.
        mutating func isStartupCrash(reportID: Int64) -> Bool? {
            var metadata = SentryKSCrashReportMetadata()
            guard sentrykscrash_readReportMetadata(reportsPath, appName, reportID, &metadata) else {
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
            var seconds = 0.0
            let found = sentrykscrash_readSystemStartTime("\(runSidecarsPath)/\(runID)/System.ksscr", &seconds)
            let start = found ? Date(timeIntervalSince1970: seconds) : nil
            startTimes.updateValue(start, forKey: runID)
            return start
        }
    }
}
