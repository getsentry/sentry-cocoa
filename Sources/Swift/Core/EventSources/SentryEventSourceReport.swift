/// What a ``SentryEventSource`` knows about a run of the app, in the form every source reports it.
///
/// The source converts its own format into the event, because only the source knows that format.
/// Everything that happens after that, such as deciding whether the event is sent, is up to the
/// ``SentryEventSourceSink`` that takes the report.
struct SentryEventSourceReport {
    /// How the report relates to the session of the run it describes.
    enum Kind {
        /// The report is the fatal event of a run that ended with it, so it is sent together with
        /// the crashed session of that run.
        ///
        /// - Parameters:
        ///   - attachmentPaths: The files the source stored for the report, such as the screenshot
        ///     taken when the app crashed.
        ///   - isRetainedOnFailure: Whether the source keeps the report and submits it again when
        ///     the sink can't take it. The crashed session is then kept for the next submission.
        case fatal(attachmentPaths: [String], isRetainedOnFailure: Bool)
        /// The report describes something that doesn't end a session, or a run whose session the
        /// SDK can't tell anymore, so it is sent as a regular event.
        ///
        /// - Parameters:
        ///   - attachments: The attachments sent with the event.
        ///   - runEnd: How the run ended according to the report, or `nil` when the report doesn't
        ///     describe the end of the run, such as a hang.
        case diagnostic(attachments: [Attachment], runEnd: RunEnd?)
        /// A frozen hang diagnostic and its own abnormal session, if the hang ended the run.
        /// A nil hint sends only the session because the diagnostic could not be collected.
        case appHang(hint: Hint?, session: SentrySession?, beforeSend: ((Event, Hint) -> Event?)?)
    }

    /// How a diagnostic says the run ended. Another source may have reported the same end as its
    /// fatal event, which the sink tells by the run ID.
    enum RunEnd: Equatable {
        /// The run ended with a crash, which the crash handler reports as its fatal event when it
        /// recorded it.
        ///
        /// - Parameter terminationReason: Why the OS ended the process, as MetricKit words it, such
        ///   as `Namespace SPRINGBOARD, Code 0x8badf00d` for a watchdog termination, or `nil` when
        ///   the diagnostic doesn't say.
        /// - Parameter hasWatchdogTerminationCategory: Whether MetricKit categorizes the crash as
        ///   a watchdog termination, which only the reports of xOS 27 say.
        case crash(terminationReason: String?, hasWatchdogTerminationCategory: Bool = false)
        /// The OS ended the run for its memory use, which the watchdog termination integration
        /// reports as its fatal event when it detected it.
        case memoryTermination

        /// Whether the run end is one the watchdog termination integration reports as a
        /// `WatchdogTermination`: a termination by the watchdog itself or for memory use.
        var isWatchdogTermination: Bool {
            switch self {
            case let .crash(terminationReason, hasWatchdogTerminationCategory):
                // Diagnostics without a category only spell the watchdog's exception code in the
                // termination reason, in either case.
                return hasWatchdogTerminationCategory
                    || terminationReason?.lowercased().contains("0x8badf00d") == true
            case .memoryTermination:
                return true
            }
        }
    }

    /// Where the crashed session a fatal report is sent with comes from.
    enum CrashedSession {
        /// The session the SDK stored for the previous run, which the first fatal event takes.
        case storedForPreviousRun
        /// The session the report carries itself, or none. A report that was held carries the
        /// session of its run, because the stored session can belong to a later run by the time
        /// the report is sent.
        case carried(SentrySession?)
    }

    /// The pipeline the report came through. The sink processes the report the way this pipeline
    /// needs.
    let source: SentryEventSource
    let kind: Kind
    /// The ID of the run the report belongs to, or `nil` when the source can't tell.
    ///
    /// The SDK creates one ID per run, see `SentryCurrentRun`, and every source stores it in a
    /// place it can read back when it reports on that run: the crash handler in the user section
    /// of its stored report, the watchdog termination integration in the persisted app state,
    /// MetricKit in a parked thread crumb or the reported states of xOS 27. Reports with the same
    /// run ID describe the same run, whichever pipeline they came through.
    let runId: SentryCurrentRun.ID?
    let event: Event
    /// Only fatal reports are sent with a crashed session.
    var crashedSession: CrashedSession = .storedForPreviousRun
}
