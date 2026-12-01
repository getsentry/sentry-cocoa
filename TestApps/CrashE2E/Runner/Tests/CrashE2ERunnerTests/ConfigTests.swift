@testable import CrashE2ERunner
import XCTest

final class ConfigTests: XCTestCase {
    func testParse_whenHarnessTimeoutIsExplicit_shouldPreserveScenariosInEitherArgumentOrder() throws {
        // -- Arrange --
        let directories = Directories.discover()

        for scenarios in [["harness-timeout,signal"], ["harness-timeout", "signal"]] {
            let scenarioArguments = ["--scenarios"] + scenarios
            let platformArguments = ["--platform", "ios"]

            for arguments in [scenarioArguments + platformArguments, platformArguments + scenarioArguments] {
                // -- Act --
                let config = try Config.parse(arguments: arguments, directories: directories)

                // -- Assert --
                XCTAssertEqual(config.platform, .ios)
                XCTAssertEqual(config.scenarios.map(\.rawValue), ["harness-timeout", "signal"])
            }
        }
    }

    func testParse_whenUsingDefaults_shouldIncludeAllDefaultCrashScenariosAndExcludeOptIns() throws {
        // -- Arrange --
        let directories = Directories.discover()
        let optInScenarios: Set<Scenario> = [.harnessTimeout, .mallocZoneLockedSignal]

        // -- Act --
        let parsed = try Config.parse(arguments: [], directories: directories)
        let initialized = Config(directories: directories)

        // -- Assert --
        XCTAssertEqual(parsed.scenarios, initialized.scenarios)
        XCTAssertEqual(parsed.scenarios, Scenario.defaultScenarios)
        XCTAssertEqual(Set(parsed.scenarios), Set(Scenario.allCases).subtracting(optInScenarios))
        XCTAssertEqual(parsed.scenarios.count, Set(parsed.scenarios).count)
    }

    func testParse_whenShardIsGiven_shouldRunOnlyThatShardsScenarios() throws {
        // -- Arrange --
        let directories = Directories.discover()

        for shard in ScenarioShard.allCases {
            // -- Act --
            let config = try Config.parse(arguments: ["--shard", "\(shard.rawValue)", "--platform", "ios"],
                                          directories: directories)

            // -- Assert --
            XCTAssertEqual(config.shard, shard)
            XCTAssertEqual(config.scenarios, shard.scenarios)
        }
    }

    func testParse_whenShardIsInvalid_shouldFail() {
        // -- Arrange --
        let directories = Directories.discover()

        for value in ["0", "3", "first", "1/2"] {
            // -- Act & Assert --
            XCTAssertThrowsError(try Config.parse(arguments: ["--shard", value], directories: directories))
        }
    }

    func testParse_whenShardAndScenariosAreCombined_shouldFailInEitherOrder() {
        // -- Arrange --
        let directories = Directories.discover()

        for arguments in [["--shard", "1", "--scenarios", "signal"], ["--scenarios", "signal", "--shard", "1"]] {
            // -- Act & Assert --
            XCTAssertThrowsError(try Config.parse(arguments: arguments, directories: directories))
        }
    }

    func testParse_whenBuildOnlyIsGiven_shouldNotSkipBuild() throws {
        // -- Arrange --
        let directories = Directories.discover()

        // -- Act --
        let config = try Config.parse(arguments: ["--build-only"], directories: directories)

        // -- Assert --
        XCTAssertTrue(config.buildOnly)
        XCTAssertFalse(config.skipBuild)
    }

    func testParse_whenBuildOnlyAndSkipBuildAreCombined_shouldFail() {
        // -- Arrange --
        let directories = Directories.discover()

        // -- Act & Assert --
        XCTAssertThrowsError(try Config.parse(arguments: ["--build-only", "--skip-build"], directories: directories))
    }
}
