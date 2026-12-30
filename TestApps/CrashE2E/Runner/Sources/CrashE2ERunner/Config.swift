import Foundation

struct Directories {
    let crashE2EDir: URL
    let repoRoot: URL

    static func discover(environment: [String: String] = ProcessInfo.processInfo.environment) -> Directories {
        if let crashE2EPath = environment["CRASH_E2E_DIR"],
           let repoRootPath = environment["SENTRY_COCOA_REPO_ROOT"] {
            return Directories(
                crashE2EDir: absoluteURL(crashE2EPath),
                repoRoot: absoluteURL(repoRootPath)
            )
        }

        let sourceFile = URL(fileURLWithPath: #filePath).standardizedFileURL
        let crashE2EDir = sourceFile
            .deletingLastPathComponent() // CrashE2ERunner
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Runner
            .deletingLastPathComponent() // CrashE2E
        let repoRoot = crashE2EDir
            .deletingLastPathComponent() // TestApps
            .deletingLastPathComponent() // repo root
        return Directories(crashE2EDir: crashE2EDir, repoRoot: repoRoot)
    }
}

enum Platform: String {
    case all
    case ios
    case macos
}

enum CrashE2EApp {
    static let iOSScheme = "CrashE2E-iOS-KSCrash"
    static let macOSScheme = "CrashE2E-macOS-KSCrash"
    static let iOSBundleID = "io.sentry.tests.CrashE2E.KSCrash.iOS"
    static let iOSAppName = "\(iOSScheme).app"
    static let macOSExecutableName = macOSScheme
}

enum Scenario: String, CaseIterable {
    // Explicit opt-in only: validates the harness, not SDK crash reporting.
    case harnessTimeout = "harness-timeout"
    case signal
    case cAssertion = "c-assertion"
    case swiftFatalError = "swift-fatal-error"
    case nsException = "ns-exception"
    case nsExceptionRethrow = "ns-exception-rethrow"
    case nsExceptionSubclass = "ns-exception-subclass"
    case cppExceptionV1 = "cpp-exception-v1"
    case cppExceptionV2 = "cpp-exception-v2"
    case cppExceptionV2Rethrow = "cpp-exception-v2-rethrow"
    case cppCaughtThenMissed = "cpp-caught-then-missed"
    case cppEmptyCapture = "cpp-empty-capture"
    case cppExceptionV2DynamicImage = "cpp-exception-v2-dynamic-image"
    case unityCxaThrow = "unity-cxa-throw"
    case unityCxaThrowV2 = "unity-cxa-throw-v2"
    case objcObject = "objc-object"
    case objcObjectAfterCaughtCPP = "objc-object-after-caught-cpp"
    case binaryImages = "binary-images"
    case ignoredSignal = "ignored-signal"
    case sigterm
    case closedSignal = "closed-signal"
    case reinitSignal = "reinit-signal"
    case closedNSException = "closed-ns-exception"
    case hybridFatalException = "hybrid-fatal-exception"
    case hybridCPPReportingDisabled = "hybrid-cpp-reporting-disabled"
    case managedRuntimeSignalChain = "managed-runtime-signal-chain"
    case managedRuntimeHandledSignal = "managed-runtime-handled-signal"
    case managedRuntimeIgnoreNextSignalSwift = "managed-runtime-ignore-next-signal-swift"
    case managedRuntimeIgnoreNextSignalObjC = "managed-runtime-ignore-next-signal-objc"
    case managedRuntimePreSDKSignal = "managed-runtime-pre-sdk-signal"
    case managedRuntimeClosedSignal = "managed-runtime-closed-signal"
    case managedRuntimeReinitSignal = "managed-runtime-reinit-signal"
    case swiftAsyncCPPExceptionV2Off = "swift-async-cpp-exception-v2-off"
    case swiftAsyncCPPExceptionV2On = "swift-async-cpp-exception-v2-on"
    case ksCrashPerReportRetry = "kscrash-per-report-retry"
    case mallocZoneLockedSignal = "malloc-zone-locked-signal"
    case crashTimeScope = "crash-time-scope"
    case crashTimeAttachments = "crash-time-attachments"
    case crashTimeReplay = "crash-time-replay"
    case crashTimeReplayAttachmentCrash = "crash-time-replay-attachment-crash"
    case memoryIntrospectionEnabled = "memory-introspection-enabled"
    case memoryIntrospectionDisabled = "memory-introspection-disabled"
    case memoryIntrospectionDefault = "memory-introspection-default"

    static let defaultScenarios: [Scenario] = [
        .signal,
        .cAssertion,
        .swiftFatalError,
        .nsException,
        .nsExceptionRethrow,
        .nsExceptionSubclass,
        // Keep the public option-off path reporter-neutral. KSCrash should continue reporting an
        // uncaught C++ exception without throw-site swapping even though it has no "V1" backend.
        .cppExceptionV1,
        .cppExceptionV2,
        .cppExceptionV2Rethrow,
        .cppCaughtThenMissed,
        .cppEmptyCapture,
        // Current Sentry Unity does not enable C++ V2, so this exercises the named-symbol
        // compatibility shim in V1/fallback context. Preserve the shim, not V1's weak report shape.
        .unityCxaThrow,
        // Runs with C++ V2 enabled and strict report assertions.
        .objcObject,
        .objcObjectAfterCaughtCPP,
        .binaryImages,
        .ignoredSignal,
        // SIGTERM is a graceful-shutdown request, not a crash. The process must terminate
        // without a report/event, and the next launch must not be classified as crashed.
        .sigterm,
        .closedSignal,
        .reinitSignal,
        .closedNSException,
        // A hybrid SDK reports a fatal exception of its runtime and aborts. The abort must not add
        // a second event.
        .hybridFatalException,
        // Without the C++ monitor, an uncaught C++ exception must still arrive as one SIGABRT.
        .hybridCPPReportingDisabled,
        .managedRuntimeSignalChain,
        .managedRuntimeHandledSignal,
        .managedRuntimeIgnoreNextSignalSwift,
        .managedRuntimeIgnoreNextSignalObjC,
        .managedRuntimePreSDKSignal,
        .managedRuntimeClosedSignal,
        .managedRuntimeReinitSignal,
        .swiftAsyncCPPExceptionV2Off,
        .swiftAsyncCPPExceptionV2On,
        // enableMemoryIntrospection must reach the crash-time writer. A marker
        // string that only memory introspection can discover must appear in the stored report and
        // event when enabled, and be absent when disabled or left at the default.
        .memoryIntrospectionEnabled,
        .memoryIntrospectionDisabled,
        .memoryIntrospectionDefault,
        .cppExceptionV2DynamicImage,
        .unityCxaThrowV2,
        .ksCrashPerReportRetry,
        .crashTimeScope,
        .crashTimeAttachments,
        .crashTimeReplay,
        .crashTimeReplayAttachmentCrash
    ]

    var requiresManagedRuntimeBuild: Bool {
        switch self {
        case .managedRuntimeSignalChain, .managedRuntimeHandledSignal,
             .managedRuntimeIgnoreNextSignalSwift, .managedRuntimeIgnoreNextSignalObjC,
             .managedRuntimePreSDKSignal, .managedRuntimeClosedSignal,
             .managedRuntimeReinitSignal:
            return true
        default:
            return false
        }
    }

    var expectsCrashTermination: Bool {
        self != .ignoredSignal && self != .managedRuntimeHandledSignal
    }

    var expectsEvent: Bool {
        switch self {
        case .managedRuntimeHandledSignal, .managedRuntimeIgnoreNextSignalSwift,
             .managedRuntimeIgnoreNextSignalObjC, .managedRuntimePreSDKSignal,
             .managedRuntimeClosedSignal, .closedSignal, .closedNSException, .ignoredSignal,
             .sigterm:
            return false
        default:
            return true
        }
    }

    /// Whether the crash must reach the reporter through its Mach exception handler.
    ///
    /// These scenarios fault on a bad address, which the kernel delivers as `EXC_BAD_ACCESS`
    /// before it becomes `SIGSEGV`. If the Mach handler fails to register or stops receiving the
    /// exception, the signal handler still reports a `SIGSEGV`, so only the mechanism type tells
    /// the two paths apart.
    var expectsMachExceptionMechanism: Bool {
        switch self {
        case .signal, .reinitSignal, .binaryImages, .crashTimeScope, .crashTimeAttachments,
             .crashTimeReplay, .memoryIntrospectionEnabled, .memoryIntrospectionDisabled,
             .memoryIntrospectionDefault:
            return true
        case .managedRuntimeSignalChain, .managedRuntimeHandledSignal,
             .managedRuntimeIgnoreNextSignalSwift, .managedRuntimeIgnoreNextSignalObjC,
             .managedRuntimePreSDKSignal, .managedRuntimeClosedSignal,
             .managedRuntimeReinitSignal:
            // KSCrash disables the Mach monitor in managed-runtime builds. Which handler reports here is incidental, not a contract,
            // so don't assert either.
            return false
        case .mallocZoneLockedSignal:
            // pthread_kill delivers a plain signal; no Mach exception is raised.
            return false
        case .cAssertion, .swiftFatalError, .harnessTimeout, .nsException, .nsExceptionRethrow, .nsExceptionSubclass,
             .cppExceptionV1, .cppExceptionV2, .cppExceptionV2Rethrow, .cppCaughtThenMissed,
             .cppEmptyCapture, .cppExceptionV2DynamicImage, .unityCxaThrow,
             .unityCxaThrowV2, .objcObject, .objcObjectAfterCaughtCPP, .ignoredSignal, .sigterm,
             .closedSignal, .closedNSException, .hybridFatalException, .hybridCPPReportingDisabled,
             .swiftAsyncCPPExceptionV2Off,
             .swiftAsyncCPPExceptionV2On, .ksCrashPerReportRetry, .crashTimeReplayAttachmentCrash:
            // Not a bad-access crash, or no event is asserted.
            return false
        }
    }

    var requiresCrashE2ETestHook: Bool {
        self == .ksCrashPerReportRetry || self == .crashTimeAttachments || self == .crashTimeReplay
            || self == .crashTimeReplayAttachmentCrash
    }
}

struct Config {
    let directories: Directories
    var platform: Platform = .all
    var scenarios: [Scenario] = Scenario.defaultScenarios
    var shard: ScenarioShard?
    var iosDestination: String?
    var iosDeviceID: String?
    var derivedDataPath: URL
    var skipBuild = false
    var buildOnly = false
    var keepArtifacts = false
    var keepGoing = false
    var artifactsDir: URL
    var quietBuild = false

    var managedRuntimeDerivedDataPath: URL {
        derivedDataPath.appendingPathComponent("ManagedRuntime", isDirectory: true)
    }

    init(directories: Directories) {
        self.directories = directories
        self.derivedDataPath = directories.repoRoot
            .appendingPathComponent("DerivedData", isDirectory: true)
            .appendingPathComponent("CrashE2E", isDirectory: true)
        self.artifactsDir = directories.crashE2EDir.appendingPathComponent("artifacts", isDirectory: true)
    }

    static func parse(arguments: [String], directories: Directories) throws -> Config {
        var parser = ConfigArgumentParser(arguments: arguments, directories: directories)
        return try parser.parse()
    }
}

struct HelpRequested: Error {}

func usage(defaults: Config) -> String {
    let knownScenarios = Scenario.allCases.map(\.rawValue).joined(separator: ", ")
    let knownShards = ScenarioShard.allCases.map { String($0.rawValue) }.joined(separator: "|")
    return """
    Usage: run-crash-e2e.sh [options]
      --platform <all|ios|macos>          Platforms to run (default: all)
      --scenarios <space/comma list>      Scenarios to run (defaults: Scenario.defaultScenarios in Config.swift).
                                          Known scenarios: \(knownScenarios)
      --shard <\(knownShards)>                       Run one fixed CI split of the default scenarios (not with --scenarios)
      --ios-destination <destination>     xcodebuild iOS destination (default: auto-selected simulator id)
      --ios-device-id <device-id>         simctl device id (default: auto-select booted/preferred iPhone simulator)
      --derived-data-path <path>          DerivedData path (default: \(defaults.derivedDataPath.path))
      --skip-build                        Reuse existing build products
      --build-only                        Generate the project and build the apps without booting a simulator
                                          or running scenarios (not with --skip-build)
      --quiet-build                       Pass -quiet to xcodebuild
      --keep-artifacts                    Keep artifacts/cache directories generated by this run
      --keep-going, -k                    Continue running remaining scenarios after a scenario failure
                                          Alias: --continue-on-error
      --artifacts-dir <path>              Artifact directory (default: \(defaults.artifactsDir.path))
      --help                              Show this help
    """
}
