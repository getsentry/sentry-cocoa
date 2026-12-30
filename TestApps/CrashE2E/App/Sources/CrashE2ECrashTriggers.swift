import Darwin
import Foundation
import Sentry

enum CrashE2ECrashTriggers {
    static func trigger(_ scenario: CrashE2EScenario) -> Never {
        prepareSDKLifecycle(for: scenario)

        switch scenario {
        case .swiftFatalError, .cAssertion:
            triggerDiagnosticCrash(scenario)
        case .signal, .closedSignal, .reinitSignal, .managedRuntimeSignalChain,
             .managedRuntimeClosedSignal, .managedRuntimeReinitSignal, .crashTimeScope,
             .crashTimeAttachments, .crashTimeReplay, .crashTimeReplayAttachmentCrash:
            SentrySDK.crash()
            abortBecauseScenarioReturned(scenario)
        case .binaryImages:
            Thread.sleep(forTimeInterval: 2.0)
            CrashE2ERuntime.loadBinaryImageAfterSDKForCrashScenario()
            Thread.sleep(forTimeInterval: 0.5)
            CrashE2ETriggerDynamicBinaryImageCrash()
            abortBecauseScenarioReturned(scenario)
        case .cppExceptionV2DynamicImage:
            Thread.sleep(forTimeInterval: 2.0)
            CrashE2ERuntime.loadCPPExceptionImageAfterSDK()
            Thread.sleep(forTimeInterval: 0.5)
            CrashE2ETriggerDynamicCPPException()
            abortBecauseScenarioReturned(scenario)
        case .ignoredSignal:
            triggerIgnoredSignal()
        case .managedRuntimeHandledSignal:
            triggerManagedRuntimeHandledSignal()
        case .managedRuntimeIgnoreNextSignalSwift, .managedRuntimeIgnoreNextSignalObjC:
            triggerManagedRuntimeIgnoredSignal(scenario)
        case .mallocZoneLockedSignal:
            CrashE2ETriggerMallocZoneLockedSignal()
            abortBecauseScenarioReturned(scenario)
        case .memoryIntrospectionEnabled, .memoryIntrospectionDisabled, .memoryIntrospectionDefault:
            CrashE2ETriggerMemoryIntrospectionMarkerCrash()
            abortBecauseScenarioReturned(scenario)
        case .nsException, .nsExceptionRethrow, .nsExceptionSubclass, .closedNSException,
             .hybridFatalException, .hybridCPPReportingDisabled, .cppExceptionV1, .cppExceptionV2, .cppExceptionV2Rethrow, .cppCaughtThenMissed,
             .cppEmptyCapture, .swiftAsyncCPPExceptionV2Off,
             .swiftAsyncCPPExceptionV2On, .unityCxaThrow,
             .unityCxaThrowV2, .objcObject, .objcObjectAfterCaughtCPP, .ksCrashRetryReportA,
             .ksCrashRetryReportB,
             .idle, .drain, .managedRuntimePreSDKSignal, .sigterm, .harnessTimeout:
            triggerExceptionScenario(scenario)
        }
    }

    private static func triggerDiagnosticCrash(_ scenario: CrashE2EScenario) -> Never {
        if scenario == .swiftFatalError {
            fatalError("CrashE2E: inventory invariant violated")
        }
        CrashE2ETriggerCAssertion()
        abortBecauseScenarioReturned(scenario)
    }

    private static func prepareSDKLifecycle(for scenario: CrashE2EScenario) {
        switch scenario {
        case .closedSignal, .closedNSException, .managedRuntimeClosedSignal:
            SentrySDK.close()
        case .reinitSignal, .managedRuntimeReinitSignal:
            CrashE2ERuntime.closeAndRestartSDK()
        default:
            return
        }
    }

    private static func triggerExceptionScenario(_ scenario: CrashE2EScenario) -> Never {
        switch scenario {
        case .nsException, .nsExceptionRethrow, .nsExceptionSubclass, .closedNSException,
             .hybridFatalException:
            triggerNSExceptionScenario(scenario)
        case .ksCrashRetryReportA, .ksCrashRetryReportB:
            let marker = scenario == .ksCrashRetryReportA
                ? "crash-e2e-kscrash-report-a"
                : "crash-e2e-kscrash-report-b"
            NSException(
                name: NSExceptionName("CrashE2EKSCrashRetryReport"),
                reason: "Crash E2E KSCrash retry report \(marker)",
                userInfo: ["crash_e2e_kscrash_report": marker]
            ).raise()
            abortBecauseScenarioReturned(scenario)
        case .cppExceptionV2Rethrow, .cppCaughtThenMissed, .cppEmptyCapture:
            triggerCPPStackScenario(scenario)
        case .cppExceptionV1, .cppExceptionV2, .hybridCPPReportingDisabled:
            CrashE2ETriggerCPPException()
            abortBecauseScenarioReturned(scenario)
        case .swiftAsyncCPPExceptionV2Off, .swiftAsyncCPPExceptionV2On:
            triggerSwiftAsyncCPPException(scenario)
        case .unityCxaThrow, .unityCxaThrowV2:
            CrashE2ETriggerUnitySentryCxaThrow()
            abortBecauseScenarioReturned(scenario)
        case .objcObject:
            // This is a modern C++ monitor scenario. The arbitrary Objective-C object throw is
            // expected to be reported by the C++ monitor, but the migration-sensitive contract is
            // for the throw-site-swapping path, not SentryCrash's weaker option-off report shape.
            CrashE2ETriggerObjCObjectException()
            abortBecauseScenarioReturned(scenario)
        case .objcObjectAfterCaughtCPP:
            // A caught C++ throw first populates the throw-site cursor. The later fatal arbitrary
            // Objective-C object must replace that cursor rather than report the stale C++ stack.
            CrashE2ETriggerObjCObjectAfterCaughtCPPException()
            abortBecauseScenarioReturned(scenario)
        case .idle, .drain, .managedRuntimePreSDKSignal, .sigterm, .harnessTimeout:
            // These scenarios never trigger a crash from inside the app.
            abortBecauseScenarioReturned(scenario)
        case .cAssertion, .swiftFatalError, .signal, .cppExceptionV2DynamicImage, .binaryImages, .ignoredSignal,
             .closedSignal, .reinitSignal, .managedRuntimeSignalChain,
             .managedRuntimeHandledSignal, .managedRuntimeIgnoreNextSignalSwift,
             .managedRuntimeIgnoreNextSignalObjC, .managedRuntimeClosedSignal,
             .managedRuntimeReinitSignal, .mallocZoneLockedSignal, .crashTimeScope,
             .crashTimeAttachments, .crashTimeReplay, .crashTimeReplayAttachmentCrash,
             .memoryIntrospectionEnabled, .memoryIntrospectionDisabled, .memoryIntrospectionDefault:
            abortBecauseScenarioReturned(scenario)
        }
    }

    private static func triggerCPPStackScenario(_ scenario: CrashE2EScenario) -> Never {
        switch scenario {
        case .cppExceptionV2Rethrow: CrashE2ERethrowSite()
        case .cppCaughtThenMissed: CrashE2ETriggerMissedCPPException()
        case .cppEmptyCapture: CrashE2ETriggerEmptyCPPException()
        default: preconditionFailure("Not a C++ stack scenario: \(scenario)")
        }
        abortBecauseScenarioReturned(scenario)
    }

    private static func triggerNSExceptionScenario(_ scenario: CrashE2EScenario) -> Never {
        switch scenario {
        case .nsException, .closedNSException:
            NSException(
                name: NSExceptionName("CrashE2ENSException"),
                reason: "Crash E2E uncaught NSException",
                userInfo: ["scenario": scenario.rawValue]
            ).raise()
        case .nsExceptionRethrow:
            CrashE2ETriggerRethrownNSException()
        case .nsExceptionSubclass:
            CrashE2ETriggerNSExceptionSubclass()
        case .hybridFatalException:
            CrashE2EHybridSDK.reportFatalExceptionAndAbort()
        default:
            break
        }
        abortBecauseScenarioReturned(scenario)
    }

    private static func triggerIgnoredSignal() -> Never {
        NSLog("CrashE2E - raising pre-SDK ignored SIGPIPE")
        raise(SIGPIPE)
        NSLog("CrashE2E - ignored SIGPIPE did not terminate the process")
        exit(0)
    }

    private static func triggerManagedRuntimeHandledSignal() -> Never {
        NSLog("CrashE2E - raising SIGSEGV for the fake managed runtime to consume")
        raise(SIGSEGV)
        NSLog("CrashE2E - fake managed runtime consumed SIGSEGV")
        exit(0)
    }

    private static func triggerManagedRuntimeIgnoredSignal(_ scenario: CrashE2EScenario) -> Never {
        switch scenario {
        case .managedRuntimeIgnoreNextSignalSwift:
            NSLog("CrashE2E - suppressing the next SIGSEGV through the Swift SPI")
            SentrySDK.internal.ignoreNextSignal(SIGSEGV)
        case .managedRuntimeIgnoreNextSignalObjC:
            NSLog("CrashE2E - suppressing the next SIGSEGV through the ObjC SPI")
            CrashE2EIgnoreNextSignalThroughObjC(SIGSEGV)
        default:
            abortBecauseScenarioReturned(scenario)
        }
        raise(SIGSEGV)
        abortBecauseScenarioReturned(scenario)
    }

    private static func triggerSwiftAsyncCPPException(_ scenario: CrashE2EScenario) -> Never {
        // This is a swiftAsyncStacktraces test, not a C++ feature test. We use a C++ V2 throw as
        // the crash carrier because its throw-site capture goes through the SentryCrash/KSCrash
        // self-thread stack cursor, which is the migration-sensitive path toggled from plain
        // backtrace() to backtrace_async(). Signal crashes use the interrupted machine context, and
        // NSException usually uses NSException.callStackReturnAddresses, so neither reliably proves
        // that the public Swift async stitching option still affects crash-backend stack capture.
        Task.detached(priority: .userInitiated) {
            await swiftAsyncLevelOne(scenario)
        }
        while true {
            Thread.sleep(forTimeInterval: 1.0)
        }
    }

    @inline(never)
    private static func swiftAsyncLevelOne(_ scenario: CrashE2EScenario) async {
        await swiftAsyncLevelTwo(scenario)
    }

    @inline(never)
    private static func swiftAsyncLevelTwo(_ scenario: CrashE2EScenario) async {
        await swiftAsyncLevelThree(scenario)
    }

    @inline(never)
    private static func swiftAsyncLevelThree(_ scenario: CrashE2EScenario) async {
        try? await Task.sleep(nanoseconds: 10_000_000)
        CrashE2ETriggerCPPException()
        abortBecauseScenarioReturned(scenario)
    }

    private static func abortBecauseScenarioReturned(_ scenario: CrashE2EScenario) -> Never {
        NSLog("CrashE2E - scenario returned unexpectedly: \(scenario.rawValue)")
        Darwin.abort()
    }
}
