// swiftlint:disable missing_docs
import Foundation

@objc(SentryLevel)
public enum SentryLevel: UInt, Sendable {
    @objc(kSentryLevelNone)
    case none = 0

    @objc(kSentryLevelDebug)
    case debug = 1

    @objc(kSentryLevelInfo)
    case info = 2

    @objc(kSentryLevelWarning)
    case warning = 3

    @objc(kSentryLevelError)
    case error = 4

    @objc(kSentryLevelFatal)
    case fatal = 5

    private static let levelNames = ["none", "debug", "info", "warning", "error", "fatal"]
}

extension SentryLevel: CustomStringConvertible {
    public var description: String {
        return Self.levelNames[Int(self.rawValue)]
    }

    static func fromName(_ name: String?) -> SentryLevel? {
        guard let name,
              let index = Self.levelNames.firstIndex(of: name),
              let level = SentryLevel(rawValue: UInt(index)) else {
            return nil
        }
        return level
    }
}

@objcMembers
@_spi(Private) public final class SentryLevelHelper: NSObject {
    public static func nameForLevel(_  level: SentryLevel) -> String {
        return level.description
    }
    
    public static func levelForName(_ name: String?) -> SentryLevel {
        .fromName(name) ?? .error
    }
}
// swiftlint:enable missing_docs
