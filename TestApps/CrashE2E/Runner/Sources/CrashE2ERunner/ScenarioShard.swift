import Foundation

/// A fixed split of `Scenario.defaultScenarios` that CI runs as separate iOS jobs.
///
/// Every default scenario belongs to exactly one shard. The first shard takes every scenario not
/// listed for the second one, so a newly added default scenario can't fall out of all shards.
/// Managed-runtime scenarios always run in the second shard, so the first shard only builds the
/// default app variant. The remaining split balances the shards' wall time, including the second
/// shard's additional managed-runtime build and the first shard's timeout-recovery test.
enum ScenarioShard: Int, CaseIterable {
    case first = 1
    case second = 2

    var scenarios: [Scenario] {
        Scenario.defaultScenarios.filter { Self.runsInSecondShard($0) == (self == .second) }
    }

    private static let secondShardDefaultBuildScenarios: Set<Scenario> = [
        .swiftAsyncCPPExceptionV2Off,
        .swiftAsyncCPPExceptionV2On,
        .memoryIntrospectionEnabled,
        .memoryIntrospectionDisabled,
        .memoryIntrospectionDefault,
        .cppExceptionV2DynamicImage,
        .unityCxaThrowV2,
        .crashTimeScope,
        .crashTimeAttachments,
        .crashTimeReplay,
        .crashTimeReplayAttachmentCrash
    ]

    private static func runsInSecondShard(_ scenario: Scenario) -> Bool {
        scenario.requiresManagedRuntimeBuild || secondShardDefaultBuildScenarios.contains(scenario)
    }
}
