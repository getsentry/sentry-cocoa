/// Writes records for one collection. The owning manager serializes calls and appends dependencies
/// before passing their IDs to later calls. Published IDs are stable for the collection's lifetime.
/// A new node has a zero count until a complete observation ends there.
protocol SentryHangPersistenceBackend: AnyObject {
    /// Fixed record limits. The manager uses them to reserve its deduplication indexes.
    var recordCapacities: SentryHangPersistence.RecordCapacities { get }

    func appendImage(_ image: SentryHangPersistence.Image) throws -> SentryHangPersistence.Image.ID
    func appendFrame(_ frame: SentryHangPersistence.Frame) throws -> SentryHangPersistence.Frame.ID
    func appendNode(_ identity: SentryHangPersistence.Node.Identity) throws -> SentryHangPersistence.Node.ID

    /// Increments only the terminal node. Counter overflow is a capacity failure, not a wraparound.
    func recordSample(endingAt terminalNodeID: SentryHangPersistence.Node.ID) throws
}
