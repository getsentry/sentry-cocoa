#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

/// Knows which event sources report on the same run at different times, and how their reports
/// become one event.
///
/// The sources don't know about each other, and neither knows that its report is held or merged.
/// The orchestrator is the one place that names both, in a ``Rule``, and decides from the options
/// which rules apply. The ``SentryEventSourceCoordinator`` asks it for the rule of a report: it
/// holds the fatal report of the rule's `heldSource` for `holdDuration`, and when `awaitedSource`
/// reports how the same run ended within that time, `merge` makes one event of the two.
///
/// Another pair of sources that describe the same thing, such as the hang tracker and MetricKit
/// for a hang, gets its own rule here instead of code in either integration.
final class SentryEventSourceOrchestrator {
    /// Says that one source waits for another, for how long, and how their reports merge.
    struct Rule {
        /// The source that reports early, whose fatal report waits.
        let heldSource: SentryEventSource
        /// The source that reports late, whose report of the run's end completes the held one.
        let awaitedSource: SentryEventSource
        /// How long the held report waits at most.
        let holdDuration: TimeInterval
        /// Makes one event of the held report and the awaited source's report of the same run.
        let merge: (_ held: SentryHeldFatalReport, _ awaited: SentryEventSourceReport, _ runEnd: SentryEventSourceReport.RunEnd) -> Event
    }

    private let rules: SentryMutex<[Rule]>

    /// - Parameter rules: The rules that apply until ``start(with:)`` replaces them. None by
    ///   default, so no report is held before the SDK started.
    init(rules: [Rule] = []) {
        self.rules = SentryMutex(rules)
    }

    /// Applies the rules whose awaited source reports with these options, in place of the ones
    /// applied before. Holding a report for a source that never reports would only delay it.
    ///
    /// The SDK calls this before it installs the integrations. So the rules are decided from the
    /// options and not by the integrations as they install, are known before the first of them
    /// reports, and don't depend on the order the integrations install in.
    func start(with options: Options) {
        use(Self.rules(for: options))
    }

    /// Applies the rules from now on, in place of the ones applied before.
    func use(_ rules: [Rule]) {
        self.rules.withLock { $0 = rules }
    }

    /// The rule that holds the fatal reports of the source, when one applies.
    func rule(holding heldSource: SentryEventSource) -> Rule? {
        rules.withLock { $0.first { $0.heldSource == heldSource } }
    }

    /// The rule that completes a held report of one source with a report of the other, when one
    /// applies.
    func rule(holding heldSource: SentryEventSource, awaiting awaitedSource: SentryEventSource) -> Rule? {
        rules.withLock { $0.first { $0.heldSource == heldSource && $0.awaitedSource == awaitedSource } }
    }

    private static func rules(for options: Options) -> [Rule] {
        #if os(iOS) || os(macOS) || os(visionOS)
        // Of MetricKit's diagnostics, these two say how a run ended: a crash diagnostic with the
        // termination reason, and a memory exception diagnostic with the memory limit.
        if !options.metrickit.enabledDiagnosticReports.isDisjoint(with: [.crash, .memoryException]) {
            return [.watchdogTerminationAwaitingMetricKit]
        }
        #endif // os(iOS) || os(macOS) || os(visionOS)
        return []
    }
}

extension SentryEventSourceOrchestrator.Rule {
    /// A watchdog termination event has no stack trace and only infers why the run ended.
    /// MetricKit knows both, but reports after the launch.
    ///
    /// MetricKit doesn't promise when, or whether, it delivers a diagnostic, so the duration only
    /// caps the delay of a watchdog termination event. Dogfooding measures how long MetricKit
    /// takes after a launch, and the value follows that.
    static let watchdogTerminationAwaitingMetricKit = SentryEventSourceOrchestrator.Rule(
        heldSource: .watchdogTermination,
        awaitedSource: .metricKit,
        holdDuration: 30,
        merge: SentryHeldFatalReportEnrichment.enrich
    )
}
