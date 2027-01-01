import Foundation

/// An HTTP status code range.
open class HttpStatusCodeRange {
    private let minValue: Int
    private let maxValue: Int

    /// The minimum HTTP status code.
    open var min: Int { minValue }

    /// The maximum HTTP status code.
    open var max: Int { maxValue }

    /// The HTTP status code min and max.
    ///
    /// The range is inclusive so the min and max is considered part of the range.
    /// For example: 400 to 499; 500 to 599; 400 to 599.
    public init(min: Int, max: Int) {
        minValue = min
        maxValue = max
    }

    /// The HTTP status code.
    ///
    /// For a single status code, for example: 400; 500.
    public init(statusCode: Int) {
        minValue = statusCode
        maxValue = statusCode
    }

    func `is`(inRange statusCode: Int) -> Bool {
        return statusCode >= minValue && statusCode <= maxValue
    }
}
