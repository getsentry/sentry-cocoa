import Foundation

extension SentryKSCrash {
    /// Sends stored reports sequentially so each report is its own cleanup and retry unit.
    /// A per-report error does not stop later IDs. Cleanup runs after the sequence finishes or
    /// cancellation stops an active sequence.
    /// Prioritized reports run first so startup crashes can complete synchronously before regular
    /// report delivery moves processing to the background queue.
    final class ReportStoreSender {
        typealias SendReport = (
            _ reportID: Int64,
            _ onCompletion: @escaping (_ processedReportCount: Int, _ error: (any Error)?) -> Void
        ) -> Void

        private let sendReport: SendReport
        private let cleanupOrphanedSidecars: () -> Void
        private let processingSession: ReportProcessingSession
        private let dispatchQueue: SentryDispatchQueueWrapper

        init(
            sendReport: @escaping SendReport,
            cleanupOrphanedSidecars: @escaping () -> Void,
            processingSession: ReportProcessingSession,
            dispatchQueue: SentryDispatchQueueWrapper
        ) {
            self.sendReport = sendReport
            self.cleanupOrphanedSidecars = cleanupOrphanedSidecars
            self.processingSession = processingSession
            self.dispatchQueue = dispatchQueue
        }

        func sendAllReports(
            _ reportIDs: [Int64],
            prioritizing shouldPrioritize: (Int64) -> Bool,
            onPrioritizedReportsCompleted: @escaping () -> Void
        ) {
            guard !processingSession.isCancelled else {
                return
            }

            var prioritizedReportIDs: [Int64] = []
            var remainingReportIDs: [Int64] = []
            for reportID in reportIDs {
                if shouldPrioritize(reportID) {
                    prioritizedReportIDs.append(reportID)
                } else {
                    remainingReportIDs.append(reportID)
                }
            }
            guard !processingSession.isCancelled else {
                return
            }
            guard !prioritizedReportIDs.isEmpty else {
                sendRegularReports(remainingReportIDs)
                return
            }

            sendReports(prioritizedReportIDs[...]) { [self] in
                guard !processingSession.isCancelled else {
                    cleanupOrphanedSidecars()
                    return
                }
                onPrioritizedReportsCompleted()
                sendRegularReports(remainingReportIDs)
            }
        }

        private func sendRegularReports(_ reportIDs: [Int64]) {
            guard !reportIDs.isEmpty else {
                cleanupOrphanedSidecars()
                return
            }
            // KSCrash reads the full report synchronously before invoking the filter.
            // The queued block keeps this sender alive after installation returns.
            dispatchQueue.dispatchAsync { [self] in
                sendReports(reportIDs[...], onCompletion: cleanupOrphanedSidecars)
            }
        }

        private func sendReports(
            _ reportIDs: ArraySlice<Int64>,
            onCompletion: @escaping () -> Void
        ) {
            guard !processingSession.isCancelled else {
                cleanupOrphanedSidecars()
                return
            }
            guard let reportID = reportIDs.first else {
                onCompletion()
                return
            }

            sendReport(reportID) { [self] processedReportCount, error in
                if let error = error {
                    SentrySDKLog.error(
                        "Error processing KSCrash report \(reportID): \(error.localizedDescription)"
                    )
                } else {
                    SentrySDKLog.debug(
                        "Processed \(processedReportCount) KSCrash report(s) for report ID \(reportID)"
                    )
                }
                sendReports(reportIDs.dropFirst(), onCompletion: onCompletion)
            }
        }
    }
}
