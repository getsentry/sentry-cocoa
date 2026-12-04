@testable import CrashE2ERunner
import XCTest

final class ConfigTests: XCTestCase {
    func testParse_whenHarnessTimeoutIsExplicit_shouldPreserveScenariosInEitherArgumentOrder() throws {
        // -- Arrange --
        let directories = Directories.discover()

        for reporter in Reporter.allCases {
            for scenarios in [["harness-timeout,signal"], ["harness-timeout", "signal"]] {
                let scenarioArguments = ["--scenarios"] + scenarios
                let reporterArguments = ["--reporter", reporter.rawValue]

                for arguments in [scenarioArguments + reporterArguments, reporterArguments + scenarioArguments] {
                    // -- Act --
                    let config = try Config.parse(arguments: arguments, directories: directories)

                    // -- Assert --
                    XCTAssertEqual(config.reporter, reporter)
                    XCTAssertEqual(config.scenarios.map(\.rawValue), ["harness-timeout", "signal"])
                }
            }
        }
    }

    func testParse_whenUsingDefaults_shouldExcludeHarnessTimeout() throws {
        // -- Arrange --
        let directories = Directories.discover()
        let argumentLists = [
            [String](), ["--reporter", "SentryCrash"],
            ["--reporter", "SentryCrash", "--reporter", "SentryCrash"]
        ]

        // -- Act --
        let configs = try argumentLists.map { try Config.parse(arguments: $0, directories: directories) }
        let defaults = [Config(directories: directories).scenarios,
                        Scenario.defaultScenarios]

        // -- Assert --
        for scenarios in defaults + configs.map(\.scenarios) {
            XCTAssertFalse(scenarios.map(\.rawValue).contains("harness-timeout"))
            XCTAssertTrue(scenarios.contains(.signal))
        }
        for config in configs {
            XCTAssertEqual(config.scenarios, Scenario.defaultScenarios)
        }
    }

    func testParse_whenScenarioWasRemoved_shouldRejectName() {
        // -- Arrange --
        let directories = Directories.discover()
        let names = [
            "cpp-exception-v2-dynamic-image", "unity-cxa-throw-v2", "kscrash-per-report-retry",
            "crash-time-scope", "crash-time-attachments", "crash-time-replay",
            "crash-time-replay-attachment-crash"
        ]

        for name in names {
            // -- Act & Assert --
            XCTAssertThrowsError(try Config.parse(arguments: ["--scenarios", name], directories: directories)) { error in
                XCTAssertTrue(error is CrashE2EFailure)
                XCTAssertTrue(String(describing: error).contains("Unknown scenario: \(name)"))
            }
        }
    }

    func testParse_whenV9OptInScenarioIsExplicit_shouldPreserveScenarioInEitherArgumentOrder() throws {
        // -- Arrange --
        let directories = Directories.discover()
        let scenarioArguments = ["--scenarios", "malloc-zone-locked-signal"]
        let reporterArguments = ["--reporter", "SentryCrash"]

        for arguments in [scenarioArguments + reporterArguments, reporterArguments + scenarioArguments] {
            // -- Act --
            let config = try Config.parse(arguments: arguments, directories: directories)

            // -- Assert --
            XCTAssertEqual(config.reporter, .sentryCrash)
            XCTAssertEqual(config.scenarios, [.mallocZoneLockedSignal])
        }
    }
}
