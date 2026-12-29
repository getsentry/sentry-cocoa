// swiftlint:disable missing_docs
struct SentryFeatureFlagEvaluation: Equatable {
    private static let spanDataKeyPrefix = "flag.evaluation."

    let flag: String
    let result: SentryFeatureFlagValueContent

    var spanDataKey: String {
        return "\(Self.spanDataKeyPrefix)\(flag)"
    }

    var contextEvaluation: Contexts.Flags.Evaluation {
        var evaluation = Contexts.Flags.Evaluation()
        evaluation.flag = flag
        evaluation.result = result.serializedValue
        return evaluation
    }

    func serializeForSpanData() -> [String: Any] {
        return [spanDataKey: result.serializedValue]
    }
}
// swiftlint:enable missing_docs
