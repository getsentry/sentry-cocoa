import Foundation

extension Contexts {
    /// Describes an HTTP response.
    public struct Response: SentryContextEntry {

        enum Key: String {
            case statusCode = "status_code"
            case headers
            case cookies
            case bodySize = "body_size"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// HTTP status code.
        public var statusCode: Int? {
            get { dictionary.contextInteger(Key.statusCode) }
            set { dictionary[Key.statusCode.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Response headers.
        public var headers: [String: String]? {
            get { dictionary[Key.headers.rawValue] as? [String: String] }
            set { dictionary[Key.headers.rawValue] = newValue }
        }

        /// Response cookies by name.
        public var cookies: [String: String]? {
            get { dictionary[Key.cookies.rawValue] as? [String: String] }
            set { dictionary[Key.cookies.rawValue] = newValue }
        }

        /// Size of the response body, in bytes.
        public var bodySize: Int64? {
            get { dictionary.contextInteger(Key.bodySize) }
            set { dictionary[Key.bodySize.rawValue] = newValue.map { NSNumber(value: $0) } }
        }
    }
}

extension Contexts {
    /// Describes the trace and span an event belongs to.
    public struct Trace: SentryContextEntry {

        enum Key: String {
            case traceId = "trace_id"
            case spanId = "span_id"
            case parentSpanId = "parent_span_id"
            case operation = "op"
            case spanDescription = "description"
            case origin
            case status
            case data
            case sampled
            case type
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Identifier of the trace.
        public var traceId: SentryId? {
            get { dictionary.contextSentryId(Key.traceId) }
            set { dictionary[Key.traceId.rawValue] = newValue?.sentryIdString }
        }

        /// Identifier of the span.
        public var spanId: SpanId? {
            get { dictionary.contextSpanId(Key.spanId) }
            set { dictionary[Key.spanId.rawValue] = newValue?.sentrySpanIdString }
        }

        /// Identifier of the parent span.
        public var parentSpanId: SpanId? {
            get { dictionary.contextSpanId(Key.parentSpanId) }
            set { dictionary[Key.parentSpanId.rawValue] = newValue?.sentrySpanIdString }
        }

        /// Operation of the span, such as `ui.load`.
        public var operation: String? {
            get { dictionary.contextString(Key.operation) }
            set { dictionary[Key.operation.rawValue] = newValue }
        }

        /// Description of the span.
        public var spanDescription: String? {
            get { dictionary.contextString(Key.spanDescription) }
            set { dictionary[Key.spanDescription.rawValue] = newValue }
        }

        /// What created the span, such as `manual`.
        public var origin: String? {
            get { dictionary.contextString(Key.origin) }
            set { dictionary[Key.origin.rawValue] = newValue }
        }

        /// Status of the span, such as `ok`.
        public var status: String? {
            get { dictionary.contextString(Key.status) }
            set { dictionary[Key.status.rawValue] = newValue }
        }

        /// Arbitrary data of the span.
        public var data: [String: Any]? {
            get { dictionary[Key.data.rawValue] as? [String: Any] }
            set { dictionary[Key.data.rawValue] = newValue }
        }

        /// Whether the trace was sampled. `nil` when it isn't decided yet.
        public var sampled: Bool? {
            get { dictionary.contextBool(Key.sampled) }
            set { dictionary[Key.sampled.rawValue] = newValue }
        }

        /// Type of the context, always `trace` when set by the SDK.
        var type: String? {
            get { dictionary.contextString(Key.type) }
            set { dictionary[Key.type.rawValue] = newValue }
        }
    }
}
