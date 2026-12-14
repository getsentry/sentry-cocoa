@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import Darwin
import Foundation
import XCTest

/// Objective-C dispatch skips `TransactionContext`'s Swift overrides while they
/// are `@nonobjc`. A Swift `TransactionContext(operation:)` call would not reproduce that.
final class SentryTransactionContextObjCInitTests: XCTestCase {

    func testInitWithOperation_whenCalledFromObjectiveC_shouldSerializeEmptyName() throws {
        try assertEmptyName(
            context(operation: "ui.load")
        )
    }

    func testInitWithOperationSampled_whenCalledFromObjectiveC_shouldSerializeEmptyName() throws {
        try assertEmptyName(
            context(operation: "db.query", sampled: .yes)
        )
    }

    func testInitWithTrace_whenCalledFromObjectiveC_shouldSerializeEmptyName() throws {
        try assertEmptyName(
            context(
                trace: SentryId(),
                spanId: SpanId(),
                parentId: SpanId(),
                operation: "http.client",
                sampled: .yes
            )
        )
    }

    func testInitWithTraceAndDescription_whenCalledFromObjectiveC_shouldSerializeEmptyName() throws {
        try assertEmptyName(
            context(
                trace: SentryId(),
                spanId: SpanId(),
                parentId: SpanId(),
                operation: "navigation",
                spanDescription: "route",
                sampled: .yes
            )
        )
    }

    private func assertEmptyName(_ context: TransactionContext) throws {
        // -- Arrange --
        let trace = SentryTracer(transactionContext: context, hub: nil)
        let transaction = Transaction(trace: trace, children: [])

        // -- Act --
        let serialized = transaction.serialize()
        let data = try JSONSerialization.data(withJSONObject: serialized)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // -- Assert --
        XCTAssertEqual(context.name, "")
        XCTAssertEqual(context.nameSource, .custom)
        XCTAssertEqual(json["transaction"] as? String, "")
        let info = try XCTUnwrap(json["transaction_info"] as? [String: Any])
        XCTAssertEqual(info["source"] as? String, "custom")
    }
}

private func send<Result>(
    _ selector: Selector,
    _ receiver: AnyObject,
    as type: Result.Type,
    _ invoke: (Result, AnyObject, Selector) -> Unmanaged<AnyObject>
) -> Unmanaged<AnyObject> {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "objc_msgSend") else {
        preconditionFailure("objc_msgSend is unavailable")
    }
    let function = unsafeBitCast(symbol, to: type)
    return invoke(function, receiver, selector)
}

private typealias Alloc = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>

private typealias InitOperation = @convention(c) (
    AnyObject, Selector, NSString
) -> Unmanaged<AnyObject>

private typealias InitOperationSampled = @convention(c) (
    AnyObject, Selector, NSString, UInt
) -> Unmanaged<AnyObject>

private typealias InitTrace = @convention(c) (
    AnyObject, Selector, SentryId, SpanId, SpanId, NSString, UInt
) -> Unmanaged<AnyObject>

private typealias InitTraceWithDescription = @convention(c) (
    AnyObject, Selector, SentryId, SpanId, SpanId, NSString, NSString, UInt
) -> Unmanaged<AnyObject>

private func context(operation: String) throws -> TransactionContext {
    let selector = NSSelectorFromString("initWithOperation:")
    return try transactionContext { allocated in
        send(selector, allocated, as: InitOperation.self) { function, receiver, selector in
            function(receiver, selector, operation as NSString)
        }
    }
}

private func context(operation: String, sampled: SentrySampleDecision) throws -> TransactionContext {
    let selector = NSSelectorFromString("initWithOperation:sampled:")
    return try transactionContext { allocated in
        send(selector, allocated, as: InitOperationSampled.self) { function, receiver, selector in
            function(receiver, selector, operation as NSString, sampled.rawValue)
        }
    }
}

private func context(
    trace: SentryId,
    spanId: SpanId,
    parentId: SpanId,
    operation: String,
    sampled: SentrySampleDecision
) throws -> TransactionContext {
    let selector = NSSelectorFromString("initWithTraceId:spanId:parentId:operation:sampled:")
    return try transactionContext { allocated in
        send(selector, allocated, as: InitTrace.self) { function, receiver, selector in
            function(
                receiver, selector, trace, spanId, parentId, operation as NSString, sampled.rawValue
            )
        }
    }
}

private func context(
    trace: SentryId,
    spanId: SpanId,
    parentId: SpanId,
    operation: String,
    spanDescription: String,
    sampled: SentrySampleDecision
) throws -> TransactionContext {
    let selector = NSSelectorFromString(
        "initWithTraceId:spanId:parentId:operation:spanDescription:sampled:"
    )
    return try transactionContext { allocated in
        send(selector, allocated, as: InitTraceWithDescription.self) { function, receiver, selector in
            function(
                receiver,
                selector,
                trace,
                spanId,
                parentId,
                operation as NSString,
                spanDescription as NSString,
                sampled.rawValue
            )
        }
    }
}

private func transactionContext(
    _ invoke: (AnyObject) -> Unmanaged<AnyObject>
) throws -> TransactionContext {
    let selector = NSSelectorFromString("alloc")
    // `alloc` returns +1. `init` consumes that retain and returns +1. Do not put the
    // allocated object in an ARC variable, or the later release double-frees it.
    let allocated = send(
        selector,
        TransactionContext.self as AnyObject,
        as: Alloc.self
    ) { function, receiver, selector in
        function(receiver, selector)
    }
    let initialized = invoke(allocated.takeUnretainedValue()).takeRetainedValue()
    return try XCTUnwrap(initialized as? TransactionContext)
}
