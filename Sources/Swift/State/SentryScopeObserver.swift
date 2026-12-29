// swiftlint:disable missing_docs
/// Gets notified of changes to a ``Scope``.
protocol SentryScopeObserver: AnyObject {
    func setUser(_ user: User?)
    func setTags(_ tags: [String: String]?)
    func setExtras(_ extras: [String: Any]?)
    func setContext(_ contexts: Contexts?)
    func setTraceContext(_ trace: Contexts.Trace?)
    func setDist(_ dist: String?)
    func setEnvironment(_ environment: String?)
    func setFingerprint(_ fingerprint: [String]?)
    func setLevel(_ level: SentryLevel)
    func setAttributes(_ attributes: [String: Any]?)
    func addSerializedBreadcrumb(_ serializedBreadcrumb: [String: Any])
    func clearBreadcrumbs()
    func clear()
}
// swiftlint:enable missing_docs
