#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif

/// Records the reports the event sources submit, without capturing them.
final class TestEventSourceSink: SentryEventSourceSink {
    var isAvailable = true
    var submittedReports: [SentryEventSourceReport] = []

    func submit(_ report: SentryEventSourceReport, beforeAccepting: () -> Bool) -> SentryEventSourceSubmissionResult {
        guard isAvailable else {
            return .unavailable
        }
        guard beforeAccepting() else {
            return .withdrawn
        }
        submittedReports.append(report)
        return .accepted
    }
}

/// Builds the event source objects the SDK uses, which end at the SDK's current hub, so a test
/// doesn't take them from the shared dependency container.
enum TestEventSources {
    /// The sink that captures on the SDK's current hub, behind a coordinator when the dependency
    /// container has a file manager, as in the SDK.
    static func hubSink() -> SentryEventSourceSink {
        // The same parts the dependency container gives its coordinator, so a run a test reports
        // through this coordinator is known to the container's coordinator too.
        let dependencies = SentryDependencyContainer.sharedInstance()
        let hubSink = SentryHubEventSourceSink(dependencies: SentrySDKCurrentHubProvider())
        guard let fileManager = dependencies.fileManager else {
            return hubSink
        }
        return SentryEventSourceCoordinator(
            downstream: hubSink,
            orchestrator: dependencies.eventSourceOrchestrator,
            fatalRunRecordStore: SentryFatalRunRecordStore(fileManager: fileManager, dateProvider: dependencies.dateProvider),
            heldFatalReportStore: SentryHeldFatalReportStore(fileManager: fileManager),
            dateProvider: dependencies.dateProvider,
            dispatchQueueWrapper: dependencies.dispatchQueueWrapper,
            notificationCenter: dependencies.notificationCenterWrapper
        )
    }

    /// The crash handler's event source, submitting to ``hubSink()``.
    static func crashHandlerEventSource() -> SentryCrashHandlerEventSource {
        SentryCrashHandlerEventSource(sink: hubSink())
    }
}
