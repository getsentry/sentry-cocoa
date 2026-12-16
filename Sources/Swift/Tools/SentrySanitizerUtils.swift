#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

private let maxSanitizeDepth: UInt = 200

enum SentrySanitizerUtils {
    static func sanitizedDictionary(_ dictionary: NSDictionary?) -> [String: Any] {
        sentry_sanitize_dictionary(dictionary) as? [String: Any] ?? [:]
    }
}

/// Recursively sanitizes an NSDictionary, converting non-serializable values to strings.
@_cdecl("sentry_sanitize_dictionary")
public func sentry_sanitize_dictionary(_ dictionary: NSDictionary?) -> NSDictionary? {
    sanitizeDictionary(dictionary, depth: 0)
}

private func sanitizeValue(_ rawValue: Any, depth: UInt) -> Any? {
    // The values come from Foundation collections, so they are objects. When casting an `Any` to
    // a class fails, the Swift runtime looks up whether the type of the value conforms to `Error`,
    // to try bridging it to `NSError`. Without the dyld closure cache, for example on simulators
    // or when launching with Instruments, every first lookup for a type scans the conformances of
    // all loaded images. Casting from `AnyObject` only checks the class of the object.
    let object = rawValue as AnyObject
    if object is NSNull {
        return rawValue
    }
    if let string = object as? NSString {
        return string as String
    }
    if object is NSNumber {
        return object
    }
    if let dict = object as? NSDictionary {
        return sanitizeDictionary(dict, depth: depth)
    }
    if let array = object as? NSArray {
        return sanitizeArray(array, depth: depth)
    }
    if let date = object as? NSDate {
        return sentry_toIso8601String(date as Date)
    }
    return String(describing: rawValue)
}

private func sanitizeDictionary(_ dictionary: NSDictionary?, depth: UInt) -> NSDictionary? {
    guard let dictionary else { return nil }
    guard type(of: dictionary).isSubclass(of: NSDictionary.self) else { return nil }
    guard depth < maxSanitizeDepth else { return nil }

    guard let dictionaryCopy = dictionary.copy() as? NSDictionary else { return nil }

    let result = NSMutableDictionary()
    for rawKey in dictionaryCopy.allKeys {
        guard let rawValue = dictionaryCopy.object(forKey: rawKey) else { continue }

        let stringKey = (rawKey as? String) ?? String(describing: rawKey)

        if stringKey.hasPrefix("__sentry") {
            continue
        }

        result.setValue(sanitizeValue(rawValue, depth: depth + 1), forKey: stringKey)
    }
    return result
}

private func sanitizeArray(_ array: NSArray, depth: UInt) -> NSArray {
    guard type(of: array).isSubclass(of: NSArray.self) else { return NSArray() }
    guard depth < maxSanitizeDepth else { return NSArray() }

    guard let arrayCopy = array.copy() as? NSArray else { return NSArray() }

    let result = NSMutableArray()
    for rawValue in arrayCopy {
        guard let sanitized = sanitizeValue(rawValue, depth: depth + 1) else { continue }
        result.add(sanitized)
    }
    return result
}
