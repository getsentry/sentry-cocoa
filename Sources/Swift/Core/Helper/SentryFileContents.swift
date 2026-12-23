// swiftlint:disable missing_docs
import Foundation

@objcMembers
@_spi(Private) public final class SentryFileContents: NSObject {
    
    // The timestamp and counter must sort first for oldest-first eviction.
    static let prioritySuffix = ".crash.json"
    public var isHighPriority: Bool { path.hasSuffix(Self.prioritySuffix) }

    public let path: String
    public let contents: Data
    
    public init(path: String, contents: Data) {
        self.path = path
        self.contents = contents
    }
}
// swiftlint:enable missing_docs
