@testable import CrashE2ERunner
import XCTest

final class ScenarioShardTests: XCTestCase {
    func testScenarios_whenCombiningAllShards_shouldCoverEveryDefaultScenarioExactlyOnce() {
        // -- Act --
        let sharded = ScenarioShard.allCases.flatMap(\.scenarios)

        // -- Assert --
        XCTAssertEqual(sharded.count, Scenario.defaultScenarios.count)
        XCTAssertEqual(Set(sharded), Set(Scenario.defaultScenarios))
        XCTAssertEqual(sharded.count, Set(sharded).count)
    }

    func testScenarios_whenSharded_shouldKeepEveryShardNonEmptyAndInDefaultOrder() {
        for shard in ScenarioShard.allCases {
            // -- Act --
            let scenarios = shard.scenarios

            // -- Assert --
            XCTAssertFalse(scenarios.isEmpty, "Shard \(shard.rawValue) is empty")
            XCTAssertEqual(scenarios, Scenario.defaultScenarios.filter(scenarios.contains))
        }
    }

    func testScenarios_whenSharded_shouldBuildOnlyDefaultVariantInFirstShard() {
        // -- Act --
        let first = ScenarioShard.first.scenarios
        let second = ScenarioShard.second.scenarios

        // -- Assert --
        // CI runs the timeout-recovery test in the first shard, which reuses the default build only.
        XCTAssertFalse(first.contains(where: \.requiresManagedRuntimeBuild))
        XCTAssertEqual(
            second.filter(\.requiresManagedRuntimeBuild),
            Scenario.defaultScenarios.filter(\.requiresManagedRuntimeBuild)
        )
    }

    func testScenarios_whenSharded_shouldExcludeOptInScenarios() {
        // -- Act --
        let sharded = Set(ScenarioShard.allCases.flatMap(\.scenarios))

        // -- Assert --
        XCTAssertFalse(sharded.contains(.harnessTimeout))
        XCTAssertFalse(sharded.contains(.mallocZoneLockedSignal))
    }
}
