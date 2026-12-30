import Foundation

// swiftlint:disable file_length
//swiftlint:disable:next type_body_length
enum EventAssertions {
    private static let binaryImageMarkerFileName = "crash-e2e-binary-images.json"

    static func assertScenario(_ scenario: Scenario, platform: String, event: [String: Any],
                               cacheRoot: URL) throws {
        try assert(string(event["level"]) == "fatal", "Expected fatal event for \(platform)/\(scenario.rawValue)")

        let exceptionValues = valuesArray(event["exception"], key: "values")
        try assert(!exceptionValues.isEmpty, "Expected at least one exception for \(platform)/\(scenario.rawValue)")
        let firstException = exceptionValues[0]
        let mechanism = dictionary(firstException["mechanism"])

        try assert(bool(mechanism["handled"]) == false, "Expected unhandled exception for \(platform)/\(scenario.rawValue)")

        let debugImages = valuesArray(event["debug_meta"], key: "images")
        try assertDebugImages(debugImages, platform: platform, scenario: scenario)

        try assertThreadPayload(
            scenario,
            platform: platform,
            firstException: firstException,
            threadValues: valuesArray(event["threads"], key: "values")
        )
        try assertScenarioSpecificFields(
            scenario,
            platform: platform,
            firstException: firstException,
            mechanism: mechanism,
            debugImages: debugImages,
            event: event,
            cacheRoot: cacheRoot
        )
    }

    private static func assertThreadPayload(_ scenario: Scenario, platform: String,
                                            firstException: [String: Any],
                                            threadValues: [[String: Any]]) throws {
        let exceptionThreadID = int(firstException["thread_id"])
        switch scenario {
        case .harnessTimeout:
            try fail("harness-timeout must time out before event validation")
        case .cppExceptionV1, .unityCxaThrow:
            // Current SentryCrash C++ V1 can report the unhandled exception while omitting the
            // actual exception/main thread from threads.values, especially on iOS. The Unity smoke
            // intentionally runs in the same V1/fallback context because Sentry Unity does not
            // enable Sentry Cocoa's C++ V2 option today. Keep this escape hatch limited to these
            // option-off scenarios. The reporting behavior remains a contract for both reporters,
            // even though KSCrash does not have a separate "V1" implementation.
            try assert(exceptionThreadID != nil,
                       "Expected exception thread id for \(platform)/\(scenario.rawValue)")
            try assert(!threadValues.isEmpty, "Expected threads for \(platform)/\(scenario.rawValue)")
        case .cppExceptionV2Rethrow, .cppCaughtThenMissed, .cppEmptyCapture, .cppExceptionV2,
             .cppExceptionV2DynamicImage, .unityCxaThrowV2,
             .swiftAsyncCPPExceptionV2Off, .swiftAsyncCPPExceptionV2On, .objcObject,
             .objcObjectAfterCaughtCPP:
            try assert(exceptionThreadID != nil,
                       "Expected exception thread id for \(platform)/\(scenario.rawValue)")
            try assertCrashedThread(threadValues, expectedThreadID: exceptionThreadID,
                                    platform: platform, scenario: scenario)
        case .cAssertion, .swiftFatalError, .signal, .reinitSignal, .binaryImages, .managedRuntimeSignalChain,
             .managedRuntimePreSDKSignal, .managedRuntimeClosedSignal,
             .managedRuntimeReinitSignal, .nsException, .nsExceptionRethrow, .nsExceptionSubclass,
             .hybridFatalException, .hybridCPPReportingDisabled,
             .ksCrashPerReportRetry, .mallocZoneLockedSignal, .crashTimeScope,
             .crashTimeAttachments, .crashTimeReplay,
             .memoryIntrospectionEnabled, .memoryIntrospectionDisabled, .memoryIntrospectionDefault:
            try assertCrashedThread(threadValues, expectedThreadID: exceptionThreadID,
                                    platform: platform, scenario: scenario)
        case .ignoredSignal, .closedSignal, .closedNSException, .managedRuntimeHandledSignal,
             .managedRuntimeIgnoreNextSignalSwift, .managedRuntimeIgnoreNextSignalObjC, .sigterm,
             .crashTimeReplayAttachmentCrash:
            return
        }
    }

    private static func assertCrashedThread(_ threadValues: [[String: Any]], expectedThreadID: Int?,
                                            platform: String, scenario: Scenario) throws {
        let crashedThreads = threadValues.filter { bool($0["crashed"]) == true }
        try assert(!crashedThreads.isEmpty, "Expected crashed thread for \(platform)/\(scenario.rawValue)")

        if let expectedThreadID {
            try assert(crashedThreads.contains { int($0["id"]) == expectedThreadID },
                       "Expected exception thread \(expectedThreadID) to be marked crashed for \(platform)/\(scenario.rawValue)")
        }
    }

    private static func assertDebugImages(_ debugImages: [[String: Any]], platform: String,
                                          scenario: Scenario) throws {
        try assert(!debugImages.isEmpty, "Expected debug images for \(platform)/\(scenario.rawValue)")

        var seenImageKeys = Set<String>()
        for image in debugImages {
            guard let imageAddress = string(image["image_addr"]),
                  let codeFile = string(image["code_file"]) else {
                continue
            }
            let imageKey = "\(imageAddress)|\(codeFile)"
            try assert(seenImageKeys.insert(imageKey).inserted,
                       "Expected no duplicate debug image for \(platform)/\(scenario.rawValue): \(imageKey)")
        }
    }

    private static func assertScenarioSpecificFields(_ scenario: Scenario, platform: String,
                                                     firstException: [String: Any],
                                                     mechanism: [String: Any],
                                                     debugImages: [[String: Any]],
                                                     event: [String: Any],
                                                     cacheRoot: URL) throws {
        let eventContext = dictionary(event["contexts"])
        switch scenario {
        case .harnessTimeout:
            try fail("harness-timeout must time out before event validation")
        case .cAssertion, .swiftFatalError, .signal, .reinitSignal, .binaryImages, .managedRuntimeSignalChain,
             .managedRuntimePreSDKSignal, .managedRuntimeClosedSignal,
             .managedRuntimeReinitSignal, .mallocZoneLockedSignal, .crashTimeScope, .crashTimeAttachments, .crashTimeReplay,
             .memoryIntrospectionEnabled, .memoryIntrospectionDisabled, .memoryIntrospectionDefault:
            try assertSignalScenario(
                scenario, firstException: firstException,
                mechanism: mechanism, architecture: string(dictionary(eventContext["device"])["arch"]),
                debugImages: debugImages,
                platform: platform,
                cacheRoot: cacheRoot
            )
            if scenario == .crashTimeScope {
                try CrashTimeScopeAssertions.assert(event, platform: platform, scenario: scenario)
            }
            try MemoryIntrospectionAsserter.assertEventIfNeeded(
                scenario: scenario, event: event, firstException: firstException, platform: platform)

        case .nsException, .nsExceptionRethrow, .nsExceptionSubclass:
            try assertNSExceptionScenario(scenario, firstException: firstException, mechanism: mechanism,
                                          eventContext: eventContext, platform: platform)

        case .cppExceptionV1, .cppExceptionV2, .swiftAsyncCPPExceptionV2Off,
             .swiftAsyncCPPExceptionV2On, .unityCxaThrow, .unityCxaThrowV2:
            try assertCPPExceptionScenario(
                scenario, firstException: firstException,
                mechanism: mechanism, platform: platform
            )

        case .cppExceptionV2Rethrow, .cppCaughtThenMissed, .cppEmptyCapture:
            try assertCPPStackScenario(scenario, firstException: firstException, mechanism: mechanism,
                                       event: event, platform: platform)

        case .cppExceptionV2DynamicImage:
            try assertDynamicCPPException(firstException, mechanism: mechanism,
                                          debugImages: debugImages, platform: platform,
                                          scenario: scenario)

        case .objcObject, .objcObjectAfterCaughtCPP:
            try assertObjCObjectThrow(firstException, mechanism: mechanism,
                                      platform: platform, scenario: scenario)
            if scenario == .objcObjectAfterCaughtCPP {
                try assertFreshObjCObjectThrowFrames(firstException, platform: platform,
                                                     scenario: scenario)
            }

        case .ignoredSignal, .closedSignal, .closedNSException, .managedRuntimeHandledSignal,
             .managedRuntimeIgnoreNextSignalSwift, .managedRuntimeIgnoreNextSignalObjC,
             .ksCrashPerReportRetry, .sigterm, .crashTimeReplayAttachmentCrash,
             .hybridFatalException, .hybridCPPReportingDisabled:
            // HybridSDKAsserter checks the hybrid SDK scenarios. The multi-launch KSCrash retry scenario has aggregate assertions in its own asserter,
            // and the no-event scenarios never reach this point. Attachment-crash proves the
            // pre-drain checkpoint, not a happy-path drain event.
            return
        }
    }

    private static func assertRuntimeDiagnostic(_ scenario: Scenario, exception: [String: Any],
                                                mechanism: [String: Any], architecture: String?) throws {
        let value = string(exception["value"]) ?? ""
        let type = string(exception["type"]) ?? "<missing>"
        let handler = string(mechanism["type"]) ?? "<missing>"
        let signal = string(dictionary(dictionary(mechanism["meta"])["signal"])["name"]) ?? "<missing>"
        let classification = "type=\(type), mechanism=\(handler), signal=\(signal)"

        if scenario == .cAssertion {
            try assert(type == "SIGABRT" && handler == "signal" && signal == "SIGABRT",
                       "Expected a C assertion reported as SIGABRT; got \(classification)")
            try assert(value.hasPrefix("Assertion failed:") && value.contains("CrashE2E: C inventory invariant violated"),
                       "Expected Darwin's assertion message in exception.value; got: \(value)")
            return
        }

        try assert(value.contains("CrashE2E: inventory invariant violated"),
                   "Expected the Swift fatalError marker in exception.value; got: \(value)")

        let breakpoint = type == "EXC_BREAKPOINT" && handler == "mach" && signal == "SIGTRAP"
        let badInstruction = type == "EXC_BAD_INSTRUCTION" && handler == "mach" && signal == "SIGILL"
        // Match the architecture reported by the app, not the runner's build architecture.
        switch architecture {
        case "arm64", "arm64e":
            try assert(breakpoint, "Expected an ARM64 Swift breakpoint; got \(classification)")
        case "x86_64":
            try assert(badInstruction, "Expected an x86_64 Swift illegal instruction; got \(classification)")
        default:
            let signalTrap = handler == "signal" && type == signal && ["SIGILL", "SIGTRAP"].contains(signal)
            try assert(breakpoint || badInstruction || signalTrap, "Expected a Swift runtime trap; got \(classification)")
        }
    }

    private static func assertCPPStackScenario(_ scenario: Scenario, firstException: [String: Any],
                                               mechanism: [String: Any], event: [String: Any], platform: String) throws {
        func appSymbols(_ entry: [String: Any]) throws -> [String] {
            let frames = valuesArray(entry["stacktrace"], key: "frames")
            return try symbolicatedFrameNames(frames.filter { string($0["package"])?.contains("CrashE2E-") == true })
        }
        let symbols = try appSymbols(firstException)
        if scenario == .cppExceptionV2Rethrow {
            try assertCPPException(firstException, mechanism: mechanism, platform: platform,
                                   scenario: scenario, expectedValue: "CrashE2ECPPRethrow")
            let threads = valuesArray(event["threads"], key: "values")
            guard let threadID = int(firstException["thread_id"]), let crashed = threads.first(where: {
                bool($0["crashed"]) == true && int($0["id"]) == threadID
            }) else { try fail("Missing linked crashed thread for C++ rethrow") }
            let threadSymbols = try appSymbols(crashed)
            try assert(threadSymbols.contains { $0.contains("CrashE2ERethrowSite") },
                       "Expected rethrow site on crashed thread: \(threadSymbols)")
            try assert(symbols.contains { $0.contains("CrashE2EThrowOrigin") },
                       "Expected original throw site on exception: \(symbols); crashed thread: \(threadSymbols)")
        } else {
            let missed = scenario == .cppCaughtThenMissed
            try assert(string(mechanism["type"]) == "cpp_exception", "Expected a C++ exception")
            let marker = missed ? "missed fatal throw" : "confirmed empty capture"
            try assert(string(firstException["value"])?.contains(marker) == true, "Missing \(marker)")
            if missed {
                try assert(symbols.contains { $0.contains("CrashE2ETriggerMissedCPPException") }, "Missing fatal origin: \(symbols)")
            } else {
                // Termination evidence is sufficient; the throw-site capture was deliberately lost.
                try assert(!symbols.isEmpty, "Missing termination-thread app frames")
            }
            try assert(!symbols.contains { $0.contains("CrashE2EThrowCaughtCPPException") }, "Stale caught origin")
        }
    }

    private static func assertNSExceptionScenario(
        _ scenario: Scenario,
        firstException: [String: Any],
        mechanism: [String: Any],
        eventContext: [String: Any],
        platform: String
    ) throws {
        let expectedTypes: [Scenario: String] = [
            .nsException: "CrashE2ENSException",
            .nsExceptionRethrow: "CrashE2ERethrownNSException",
            .nsExceptionSubclass: "CrashE2ENSExceptionSubclass"
        ]
        guard let expectedType = expectedTypes[scenario] else {
            try fail("Unexpected NSException scenario: \(scenario.rawValue)")
        }
        try assertNSException(firstException, eventContext: eventContext,
                              expectedType: expectedType, platform: platform,
                              scenario: scenario)
        if scenario == .nsExceptionRethrow {
            try assert(string(mechanism["type"]) == "nsexception",
                       "Expected NSException mechanism for \(platform)/\(scenario.rawValue)")
        }
    }

    private static func assertCPPExceptionScenario(
        _ scenario: Scenario,
        firstException: [String: Any],
        mechanism: [String: Any],
        platform: String
    ) throws {
        let expectedValue = (scenario == .unityCxaThrow || scenario == .unityCxaThrowV2)
            ? "CrashE2EUnitySentryCxaThrowException"
            : "CrashE2ECPPException"
        try assertCPPException(
            firstException,
            mechanism: mechanism,
            platform: platform,
            scenario: scenario,
            expectedValue: expectedValue
        )
        if scenario == .swiftAsyncCPPExceptionV2On {
            try assertSwiftAsyncFrames(firstException, platform: platform, scenario: scenario)
        }
    }

    private static func assertSignalScenario(_ scenario: Scenario,
                                             firstException: [String: Any],
                                             mechanism: [String: Any], architecture: String?,
                                             debugImages: [[String: Any]], platform: String,
                                             cacheRoot: URL) throws {
        // These runtime traps carry a diagnostic rather than the bad-access fault tested below.
        if scenario == .cAssertion || scenario == .swiftFatalError {
            try assertRuntimeDiagnostic(scenario, exception: firstException, mechanism: mechanism, architecture: architecture)
            return
        }
        let exceptionType = string(firstException["type"])
        let signalName = string(dictionary(dictionary(mechanism["meta"])["signal"])["name"])
        try assert(exceptionType == "EXC_BAD_ACCESS" || signalName == "SIGSEGV",
                   "Expected signal/mach exception for \(platform)/\(scenario.rawValue)")
        if scenario.expectsMachExceptionMechanism && platformHasMachExceptionMonitor(platform) {
            let mechanismType = string(mechanism["type"]) ?? "<missing>"
            try assert(mechanismType == "mach" && exceptionType == "EXC_BAD_ACCESS",
                       "Expected the Mach exception handler to report EXC_BAD_ACCESS for \(platform)/\(scenario.rawValue), got mechanism \(mechanismType) and type \(exceptionType ?? "<missing>")")
        }
        if scenario == .binaryImages {
            try assertBinaryImageScenario(debugImages, platform: platform, cacheRoot: cacheRoot)
        }
    }

    /// Both reporters install a Mach exception monitor on iOS, macOS, Mac Catalyst and visionOS,
    /// but not on tvOS or watchOS. Keep this list explicit so a new platform has to opt in.
    private static func platformHasMachExceptionMonitor(_ platform: String) -> Bool {
        platform == "ios" || platform == "macos"
    }

    private static func assertNSException(_ firstException: [String: Any],
                                          eventContext: [String: Any], expectedType: String,
                                          platform: String, scenario: Scenario) throws {
        try assert(string(firstException["type"]) == expectedType,
                   "Expected NSException type for \(platform)/\(scenario.rawValue)")
        let userInfoContext = dictionary(eventContext["user info"])
        try assert(string(userInfoContext["scenario"]) == scenario.rawValue,
                   "Expected NSException userInfo scenario for \(platform)/\(scenario.rawValue)")
    }

    private static func assertBinaryImageScenario(_ debugImages: [[String: Any]], platform: String,
                                                  cacheRoot: URL) throws {
        let markerURL = cacheRoot.appendingPathComponent(binaryImageMarkerFileName)
        guard FileManager.default.fileExists(atPath: markerURL.path) else {
            try fail("Expected binary image marker file for \(platform): \(markerURL.path)")
        }

        let data = try Data(contentsOf: markerURL)
        let jsonObject = try JSONSerialization.jsonObject(with: data)
        guard let marker = jsonObject as? [String: Any],
              let beforeSDKPath = string(marker["before_sdk_path"]),
              let afterSDKPath = string(marker["after_sdk_path"]),
              !beforeSDKPath.isEmpty,
              !afterSDKPath.isEmpty else {
            try fail("Invalid binary image marker file for \(platform): \(markerURL.path)")
        }
        let codeFiles = debugImages.compactMap { string($0["code_file"]) }
        try assert(codeFiles.contains { isMainAppImage($0, platform: platform) },
                   "Expected main app image for \(platform)/binary-images")
        try assert(codeFiles.contains { isDyldImage($0) },
                   "Expected dyld image for \(platform)/binary-images")
        try assert(codeFiles.contains { isExpectedSystemImage($0) },
                   "Expected system image for \(platform)/binary-images")
        try assert(beforeSDKPath != afterSDKPath,
                   "Expected different before/after dynamic images for \(platform)/binary-images")
        try assert(debugImagesContainPath(debugImages, expectedPath: beforeSDKPath),
                   "Expected before-SDK dynamic image in debug images for \(platform): \(beforeSDKPath)")
        try assert(debugImagesContainPath(debugImages, expectedPath: afterSDKPath),
                   "Expected after-SDK dynamic image in debug images for \(platform): \(afterSDKPath)")
    }

    private static func assertSwiftAsyncFrames(_ firstException: [String: Any], platform: String,
                                               scenario: Scenario) throws {
        let frames = valuesArray(firstException["stacktrace"], key: "frames")
        let appFrames = frames.filter { string($0["package"])?.contains("CrashE2E-") == true }
        try assert(appFrames.count >= 4,
                   "Expected stitched Swift async app frames for \(platform)/\(scenario.rawValue)")

        let symbols = try symbolicatedFrameNames(appFrames)
        try assertFrameSymbolsContain(symbols, inOrder: [
            "triggerSwiftAsyncCPPException",
            "swiftAsyncLevelOne",
            "swiftAsyncLevelTwo",
            "swiftAsyncLevelThree",
            "CrashE2ETriggerCPPException"
        ], platform: platform, scenario: scenario)
    }

    static func symbolicatedFrameNames(_ frames: [[String: Any]]) throws -> [String] {
        let processRunner = ProcessRunner()
        return try frames.map { frame in
            try processRunner.runOutput(
                "xcrun",
                ["atos", "-o", string(frame["package"]) ?? "",
                 "-l", string(frame["image_addr"]) ?? "",
                 string(frame["instruction_addr"]) ?? ""]
            )
        }
    }

    static func assertFrameSymbolsContain(_ symbols: [String], inOrder expectedSymbols: [String],
                                          platform: String, scenario: Scenario) throws {
        var searchStartIndex = symbols.startIndex
        for expectedSymbol in expectedSymbols {
            guard let matchIndex = symbols[searchStartIndex...]
                .firstIndex(where: { $0.contains(expectedSymbol) }) else {
                try fail("Expected symbol \(expectedSymbol) in \(platform)/\(scenario.rawValue) stack: \(symbols)")
            }
            searchStartIndex = symbols.index(after: matchIndex)
        }
    }

    private static func assertObjCObjectThrow(_ firstException: [String: Any], mechanism: [String: Any],
                                              platform: String, scenario: Scenario) throws {
        try assert(string(firstException["type"]) == "C++ Exception",
                   "Expected Objective-C object throw to be reported by C++ monitor for \(platform)/\(scenario.rawValue)")
        try assert(string(mechanism["type"]) == "cpp_exception",
                   "Expected C++ exception mechanism for \(platform)/\(scenario.rawValue)")
        let value = string(firstException["value"]) ?? ""
        try assert(value.contains("CrashE2EThrownObject"),
                   "Expected thrown Objective-C object class in value for \(platform)/\(scenario.rawValue)")
    }

    private static func assertFreshObjCObjectThrowFrames(_ firstException: [String: Any],
                                                         platform: String,
                                                         scenario: Scenario) throws {
        let frames = valuesArray(firstException["stacktrace"], key: "frames")
        let appFrames = frames.filter { string($0["package"])?.contains("CrashE2E-") == true }
        try assert(!appFrames.isEmpty,
                   "Expected Objective-C throw-site app frames for \(platform)/\(scenario.rawValue)")

        let symbols = try symbolicatedFrameNames(appFrames)
        try assert(symbols.contains { $0.contains("CrashE2ETriggerObjCObjectAfterCaughtCPPException") },
                   "Expected current Objective-C throw site for \(platform)/\(scenario.rawValue): \(symbols)")
        try assert(!symbols.contains { $0.contains("CrashE2EThrowCaughtCPPException") },
                   "Expected stale caught C++ throw site to be absent for \(platform)/\(scenario.rawValue): \(symbols)")
    }

    private static func assertCPPException(_ firstException: [String: Any], mechanism: [String: Any],
                                           platform: String, scenario: Scenario,
                                           expectedValue: String) throws {
        try assert(string(firstException["type"]) == "C++ Exception",
                   "Expected C++ exception type for \(platform)/\(scenario.rawValue)")
        try assert(string(mechanism["type"]) == "cpp_exception",
                   "Expected C++ exception mechanism for \(platform)/\(scenario.rawValue)")
        let value = string(firstException["value"]) ?? ""
        try assert(value.contains("runtime_error") && value.contains(expectedValue),
                   "Expected runtime_error value for \(platform)/\(scenario.rawValue)")
    }

    private static func assertDynamicCPPException(_ firstException: [String: Any],
                                                  mechanism: [String: Any],
                                                  debugImages: [[String: Any]],
                                                  platform: String,
                                                  scenario: Scenario) throws {
        try assertCPPException(
            firstException,
            mechanism: mechanism,
            platform: platform,
            scenario: scenario,
            expectedValue: "CrashE2EDynamicImageCPPException"
        )

        let imageName = "CrashE2EDynamicImageAfter.dylib"
        try assert(debugImagesContainPath(debugImages, expectedPath: imageName),
                   "Expected dynamically loaded C++ image for \(platform)/\(scenario.rawValue)")

        let frames = valuesArray(firstException["stacktrace"], key: "frames")
        let dynamicFrames = frames.filter {
            guard let package = string($0["package"]) else { return false }
            return URL(fileURLWithPath: package).lastPathComponent == imageName
        }
        try assert(!dynamicFrames.isEmpty,
                   "Expected dynamic C++ throw-site frame for \(platform)/\(scenario.rawValue)")

        let symbols = try symbolicatedFrameNames(dynamicFrames)
        try assert(symbols.contains { $0.contains("CrashE2EDynamicImageThrowCPPException") },
                   "Expected dynamic C++ throw symbol for \(platform)/\(scenario.rawValue): \(symbols)")
    }

    private static func debugImagesContainPath(_ debugImages: [[String: Any]], expectedPath: String) -> Bool {
        let expectedLastPathComponent = URL(fileURLWithPath: expectedPath).lastPathComponent
        return debugImages.contains { image in
            guard let codeFile = string(image["code_file"]) else { return false }
            let codeFileLastPathComponent = URL(fileURLWithPath: codeFile).lastPathComponent
            return codeFile == expectedPath
                || codeFile.hasSuffix(expectedPath)
                || expectedPath.hasSuffix(codeFile)
                || codeFileLastPathComponent == expectedLastPathComponent
        }
    }

    private static func isMainAppImage(_ codeFile: String, platform: String) -> Bool {
        let lastPathComponent = URL(fileURLWithPath: codeFile).lastPathComponent
        if platform == "ios" {
            return lastPathComponent == "CrashE2E-iOS"
                || lastPathComponent == "CrashE2E-iOS.debug.dylib"
                || lastPathComponent == "CrashE2E-iOS-KSCrash"
                || lastPathComponent == "CrashE2E-iOS-KSCrash.debug.dylib"
        }
        return lastPathComponent == "CrashE2E-macOS"
            || lastPathComponent == "CrashE2E-macOS-KSCrash"
    }

    private static func isDyldImage(_ codeFile: String) -> Bool {
        codeFile == "dyld" || codeFile.hasSuffix("/dyld") || codeFile.contains("/dyld_sim")
    }

    private static func isExpectedSystemImage(_ codeFile: String) -> Bool {
        codeFile.contains("Foundation.framework")
            || codeFile.contains("CoreFoundation.framework")
            || codeFile.contains("/System/Library/")
            || codeFile.contains("/usr/lib/")
    }

    static func assert(_ condition: Bool, _ message: String) throws {
        guard condition else { throw ReportAssertionFailure(message: message) }
    }

    static func dictionary(_ value: Any?) -> [String: Any] {
        value as? [String: Any] ?? [:]
    }

    static func valuesArray(_ parent: Any?, key: String) -> [[String: Any]] {
        guard let dict = parent as? [String: Any], let values = dict[key] as? [Any] else {
            return []
        }
        return values.compactMap { $0 as? [String: Any] }
    }

    static func string(_ value: Any?) -> String? {
        value as? String
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return nil
    }

    private static func int(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }
}
