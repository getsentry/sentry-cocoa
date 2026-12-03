internal import _SentryPrivate

enum SentryDictionaryDecoder {
    // MARK: - Bool

    static func bool(_ dictionary: [String: Any], _ key: String) -> Bool? {
        guard let value = dictionary[key], !(value is NSNull) else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }

    static func isBool(_ number: NSNumber) -> Bool {
        String(cString: number.objCType) == "c" || String(cString: number.objCType) == "B"
    }

    // MARK: - UInt

    static func uint(_ dictionary: [String: Any], _ key: String) -> UInt? {
        guard let value = dictionary[key], !(value is NSNull), let number = value as? NSNumber else {
            return nil
        }
        guard number.intValue >= 0 else {
            return nil
        }
        return number.uintValue
    }

    // MARK: - Dictionary

    static func dictionary(_ dictionary: [String: Any], _ key: String) -> [String: Any]? {
        guard let value = dictionary[key], !(value is NSNull) else {
            return nil
        }
        return value as? [String: Any]
    }

    // MARK: - Callbacks

    /// Native blocks must match the callback signature for the given key.
    static func callback<Value: AnyObject, Context: AnyObject>(
        _ dictionary: [String: Any], _ key: String
    ) -> ((Value, Context) -> Value?)? {
        let value = dictionary[key]
        if let callback = value as? ((Value, Context) -> Value?) {
            return callback
        }
        // A native block read from NSDictionary can't be cast to a Swift closure.
        guard let block = SentryDictionary.objectPairBlock(from: value) else { return nil }
        return { value, context in block(value, context) as? Value }
    }

    // MARK: - Array

    static func strings(_ dictionary: [String: Any], _ key: String) -> [String]? {
        guard let value = dictionary[key], !(value is NSNull) else {
            return nil
        }
        return (value as? [Any])?.compactMap { $0 as? String }
    }
}
