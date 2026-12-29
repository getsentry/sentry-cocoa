internal import _SentryPrivate

extension SentryScopePersistentStore {
    func encode(contexts: Contexts) -> Data? {
        return encode(contexts.dictionary, "context", true)
    }
    
    func decodeContext(from data: Data) -> Contexts? {
        // Every entry the scope writes is a dictionary, so other values mean the file is corrupt.
        let entries: [String: [String: Any]]? = decode(from: data, "context")
        return entries.map { Contexts($0) }
    }
}
