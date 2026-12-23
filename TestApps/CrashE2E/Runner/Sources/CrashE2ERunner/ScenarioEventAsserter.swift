import Foundation

enum ScenarioEventAsserter {
    static func assertScenarioEvent(_ scenario: Scenario, cacheRoot: URL,
                                    platform: String, artifactsDir: URL) throws {
        if scenario == .crashDuringHang {
            try assertCrashDuringHang(cacheRoot: cacheRoot, platform: platform, artifactsDir: artifactsDir)
            return
        }
        let events = try EnvelopeReader.exceptionEvents(in: cacheRoot)
        if !scenario.expectsEvent {
            guard events.isEmpty else {
                throw ReportAssertionFailure(message: "Expected no event envelope for \(platform)/\(scenario.rawValue) under \(cacheRoot.path), found \(events.count)")
            }
            log("✅ \(platform)/\(scenario.rawValue) no-event assertion passed.")
            return
        }

        guard events.count == 1 else {
            throw ReportAssertionFailure(message: "Expected exactly one event envelope for \(platform)/\(scenario.rawValue) under \(cacheRoot.path), found \(events.count)")
        }

        let eventPath = artifactsDir.appendingPathComponent("\(platform)-\(scenario.rawValue)-event.json")
        let event = events[0]
        try EnvelopeReader.writeEvent(event, to: eventPath)
        log("Extracted event: \(eventPath.path)")

        do {
            try EventAssertions.assertScenario(scenario, platform: platform, event: event, cacheRoot: cacheRoot)
        } catch {
            log("Event JSON:")
            print(prettyJSON(event))
            throw error
        }

        log("✅ \(platform)/\(scenario.rawValue) assertions passed.")
    }

    private static func assertCrashDuringHang(cacheRoot: URL, platform: String, artifactsDir: URL) throws {
        let envelopes = try EnvelopeReader.envelopes(in: cacheRoot)
        let pairs = envelopes.flatMap { items in
            items.compactMap(EnvelopeReader.exceptionEvent(from:)).map { (event: $0, items: items) }
        }
        try EventAssertions.assert(pairs.count == 2, "Expected one crash event and one hang event, found \(pairs.count)")
        guard let hang = pairs.first(where: { mechanism(of: $0.event)["type"] as? String == "AppHangV3" }),
              let crash = pairs.first(where: { mechanism(of: $0.event)["type"] as? String != "AppHangV3" }) else {
            throw ReportAssertionFailure(message: "Expected an independent crash and a V3 hang event")
        }
        try EventAssertions.assertScenario(.crashDuringHang, platform: platform, event: crash.event, cacheRoot: cacheRoot)
        let crashException = EventAssertions.valuesArray(crash.event["exception"], key: "values").first
        try EventAssertions.assert(!EventAssertions.valuesArray(crashException?["stacktrace"], key: "frames").isEmpty, "Expected the independent crash's stack")
        let hangException = EventAssertions.valuesArray(hang.event["exception"], key: "values").first
        try EventAssertions.assert(hangException?["type"] as? String == "FatalAppHang", "Expected the fatal hang exception type")
        try EventAssertions.assert(hangException?["stacktrace"] == nil, "Use the flame graph rather than an exception stack for the hang")
        try EventAssertions.assert(hang.event["level"] as? String == "fatal", "Expected a fatal hang")
        let hangMechanism = mechanism(of: hang.event)
        try EventAssertions.assert(hangMechanism["handled"] as? Bool == false, "Expected an unhandled hang")
        try EventAssertions.assert(hangMechanism["synthetic"] as? Bool == true, "Expected a synthetic hang mechanism")
        let context = EventAssertions.dictionary(EventAssertions.dictionary(hang.event["contexts"])["app_hang"])
        try EventAssertions.assert((context["duration"] as? Double ?? 0) > 0, "Expected a positive hang duration in the app hang context")
        let mechanismData = EventAssertions.dictionary(hangMechanism["data"])
        try EventAssertions.assert(mechanismData["app_hang_duration"] == nil, "Hang duration must not appear in mechanism data")
        try EventAssertions.assert(EventAssertions.string(hang.event["event_id"]) != EventAssertions.string(crash.event["event_id"]), "Expected separate event IDs")
        try EventAssertions.assert(hang.items.contains {
            $0.header["filename"] as? String == "flamegraph.json" && $0.header["attachment_type"] as? String == "event.flamegraph" && !$0.payload.isEmpty
        }, "Expected the flame graph in the fatal hang envelope")
        let sessions = envelopes.flatMap { $0 }.filter { $0.header["type"] as? String == "session" }.compactMap { $0.json?["status"] as? String }
        try EventAssertions.assert(sessions.filter { $0 == "crashed" }.count == 1 && !sessions.contains("abnormal"), "Only the crash should end the session")
        try EnvelopeReader.writeEvent(crash.event, to: artifactsDir.appendingPathComponent("\(platform)-crash-during-hang-crash.json"))
        try EnvelopeReader.writeEvent(hang.event, to: artifactsDir.appendingPathComponent("\(platform)-crash-during-hang-hang.json"))
        log("✅ \(platform)/crash-during-hang assertions passed.")
    }

    private static func mechanism(of event: [String: Any]) -> [String: Any] {
        EventAssertions.dictionary(EventAssertions.valuesArray(event["exception"], key: "values").first?["mechanism"])
    }
}
