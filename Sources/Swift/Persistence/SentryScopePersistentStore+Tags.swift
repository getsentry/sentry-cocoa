#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

extension SentryScopePersistentStore {
    func encode(tags: [String: String]) -> Data? {
        return encode(tags, "tags", false)
    }
    
    func decodeTags(from data: Data) -> [String: String]? {
        return decode(from: data, "tags")
    }
}
