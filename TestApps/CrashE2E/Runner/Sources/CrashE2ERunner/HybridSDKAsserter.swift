import Foundation

/// Assertions for the scenarios that use the SDK the way a hybrid SDK does.
enum HybridSDKAsserter {
    static func assertIfNeeded(_ scenario: Scenario, event: [String: Any], platform: String,
                               cacheRoot: URL) throws {
        guard scenario == .hybridFatalException || scenario == .hybridCPPReportingDisabled else { return }

        let exception = EventAssertions.valuesArray(event["exception"], key: "values").first ?? [:]
        let mechanism = EventAssertions.dictionary(exception["mechanism"])
        if scenario == .hybridCPPReportingDisabled {
            try assertAbortSignal(exception, mechanism: mechanism, platform: platform)
            return
        }
        try assertFatalException(event, exception: exception, mechanism: mechanism, platform: platform,
                                 cacheRoot: cacheRoot)
        try assertCrashedLastRun(cacheRoot: cacheRoot, platform: platform)
    }

    private static func assertFatalException(_ event: [String: Any], exception: [String: Any],
                                             mechanism: [String: Any], platform: String,
                                             cacheRoot: URL) throws {
        let scenario = Scenario.hybridFatalException
        try EventAssertions.assert(
            EventAssertions.string(exception["type"]) == "CrashE2EHybridException",
            "Expected the name of the reported exception for \(platform)/\(scenario.rawValue)")
        try EventAssertions.assert(
            EventAssertions.string(exception["value"]) == "Crash E2E hybrid SDK exception",
            "Expected the reason of the reported exception for \(platform)/\(scenario.rawValue)")
        try EventAssertions.assert(
            EventAssertions.string(mechanism["type"]) == "nsexception",
            "Expected NSException mechanism for \(platform)/\(scenario.rawValue)")
        try assertFrames(exception, platform: platform, scenario: scenario, cacheRoot: cacheRoot)
        try CrashTimeScopeAssertions.assert(event, platform: platform, scenario: scenario)
    }

    private static func assertAbortSignal(_ exception: [String: Any], mechanism: [String: Any],
                                          platform: String) throws {
        let type = EventAssertions.string(exception["type"]) ?? "<missing>"
        let handler = EventAssertions.string(mechanism["type"]) ?? "<missing>"
        try EventAssertions.assert(
            type == "SIGABRT" && handler == "signal",
            "Expected SIGABRT instead of a C++ exception for "
                + "\(platform)/\(Scenario.hybridCPPReportingDisabled.rawValue), got type \(type) and mechanism \(handler)")
    }

    private static func assertCrashedLastRun(cacheRoot: URL, platform: String) throws {
        let scenario = Scenario.hybridFatalException
        let lastRunStatus = try SigtermScenarioAsserter.lastRunStatus(
            cacheRoot: cacheRoot, platform: platform, scenario: scenario)
        try EventAssertions.assert(
            lastRunStatus == "didCrash",
            "Expected lastRunStatus didCrash for \(platform)/\(scenario.rawValue), got \(lastRunStatus)")

        let crashedSessions = try EnvelopeReader.sessions(in: cacheRoot)
            .filter { EventAssertions.string($0["status"]) == "crashed" }
        try EventAssertions.assert(
            crashedSessions.count == 1,
            "Expected one crashed session for \(platform)/\(scenario.rawValue), found \(crashedSessions.count)")
    }

    private static func assertFrames(_ exception: [String: Any], platform: String,
                                     scenario: Scenario, cacheRoot: URL) throws {
        let markerURL = cacheRoot.appendingPathComponent("crash-e2e-hybrid-return-addresses.json")
        guard let addresses = try JSONSerialization.jsonObject(with: Data(contentsOf: markerURL)) as? [String],
              !addresses.isEmpty else {
            try fail("Malformed return addresses marker for \(platform)/\(scenario.rawValue): \(markerURL.path)")
        }

        let frames = EventAssertions.valuesArray(exception["stacktrace"], key: "frames")
        let frameAddresses = frames.compactMap { EventAssertions.string($0["instruction_addr"]) }
        // Return addresses are ordered from youngest to oldest, and event frames the other way around.
        try EventAssertions.assert(
            frameAddresses == addresses.reversed(),
            "Expected the return addresses of the exception for \(platform)/\(scenario.rawValue): "
                + "\(Array(addresses.reversed())), got \(frameAddresses)")

        // Only symbolicate the two youngest frames, because each one starts an atos process.
        try EventAssertions.assertFrameSymbolsContain(
            try EventAssertions.symbolicatedFrameNames(Array(frames.suffix(2))),
            inOrder: ["hybridExceptionOrigin", "hybridExceptionThrowSite"],
            platform: platform, scenario: scenario)
    }
}
