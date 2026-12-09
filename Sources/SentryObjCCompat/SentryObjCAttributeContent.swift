// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

// Stored property must be pointer-sized so the compiler emits a static _OBJC_CLASS_$_ symbol
// on x86_64 under -enable-library-evolution. Without boxing, the resilient enum layout forces
// runtime class realization, which drops the linker symbol.
@objc(SentryObjCAttributeContent) public final class SentryObjCAttributeContent: NSObject {
    private let content: Box<SentryAttributeContent>

    internal init(_ content: SentryAttributeContent) {
        self.content = Box(content)
    }

    internal func toAttributeContent() -> SentryAttributeContent {
        content.value
    }

    @objc public static func string(_ value: String) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.string(value))
    }

    @objc public static func boolean(_ value: Bool) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.boolean(value))
    }

    @objc public static func integer(_ value: Int) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.integer(value))
    }

    @objc public static func double(_ value: Double) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.double(value))
    }

    @objc public static func stringArray(_ values: [String]) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.stringArray(values))
    }

    @objc public static func booleanArray(_ values: [Bool]) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.booleanArray(values))
    }

    @objc public static func integerArray(_ values: [Int]) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.integerArray(values))
    }

    @objc public static func doubleArray(_ values: [Double]) -> SentryObjCAttributeContent {
        SentryObjCAttributeContent(.doubleArray(values))
    }

    @objc public var type: String {
        switch content.value {
        case .string: return "string"
        case .boolean: return "boolean"
        case .integer: return "integer"
        case .double: return "double"
        case .stringArray: return "string[]"
        case .booleanArray: return "boolean[]"
        case .integerArray: return "integer[]"
        case .doubleArray: return "double[]"
        @unknown default: return "unknown"
        }
    }

    @objc public var value: Any {
        switch content.value {
        case .string(let v): return v
        case .boolean(let v): return v
        case .integer(let v): return v
        case .double(let v): return v
        case .stringArray(let v): return v
        case .booleanArray(let v): return v
        case .integerArray(let v): return v
        case .doubleArray(let v): return v
        @unknown default: return NSNull()
        }
    }
}

// swiftlint:enable missing_docs
