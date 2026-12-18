@_spi(Private) @testable import Sentry
import _SentryPrivate
import SentryTestUtils
import XCTest

class SentryBreadcrumbTests: XCTestCase {

    private class Fixture {
        let breadcrumb: Breadcrumb
        let date: Date
        
        let category = "category"
        let type = "user"
        let origin = "origin"
        let message = "Click something"
        
        init() {
            date = Date(timeIntervalSince1970: 10)

            breadcrumb = Breadcrumb()
            breadcrumb.level = SentryLevel.info
            breadcrumb.timestamp = date
            breadcrumb.category = category
            breadcrumb.type = type
            breadcrumb.origin = origin
            breadcrumb.message = message
            breadcrumb.setData(value: ["data": "data", "date": date] as [String: Any], key: "some")
        }
        
        var dateAs8601String: String {
            return sentry_toIso8601String(date as Date)
        }
    }
    
    private let fixture = Fixture()

    func testInitWithDictionary() {
        let dict: [String: Any] = [
            "level": "info",
            "timestamp": fixture.dateAs8601String,
            "category": fixture.category,
            "type": fixture.type,
            "origin": fixture.origin,
            "message": fixture.message,
            "data": ["foo": "bar"]
        ]
        let breadcrumb = SentrySDK.internal.breadcrumbs.fromDictionary(dict)
        
        XCTAssertEqual(breadcrumb.level, SentryLevel.info)
        XCTAssertEqual(breadcrumb.timestamp, fixture.date)
        XCTAssertEqual(breadcrumb.category, fixture.category)
        XCTAssertEqual(breadcrumb.type, fixture.type)
        XCTAssertEqual(breadcrumb.origin, fixture.origin)
        XCTAssertEqual(breadcrumb.message, fixture.message)
        XCTAssertEqual(breadcrumb.data as? [String: String], ["foo": "bar"])
    }

    func testInitWithLevelCategoryData() {
        let breadcrumb = Breadcrumb(level: .warning, category: "test", data: ["foo": "bar", "baz": 1])

        XCTAssertEqual(breadcrumb.level, SentryLevel.warning)
        XCTAssertEqual(breadcrumb.category, "test")
        XCTAssertNotNil(breadcrumb.timestamp)
        XCTAssertEqual(breadcrumb.data?["foo"] as? String, "bar")
        XCTAssertEqual(breadcrumb.data?["baz"] as? Int, 1)
    }

    func testInitWithLevelCategoryData_whenDataIsEmpty() {
        let breadcrumb = Breadcrumb(level: .info, category: "test", data: [:])

        XCTAssertEqual(breadcrumb.category, "test")
        XCTAssertEqual(breadcrumb.data?.isEmpty, true)
    }
    
    func testHash() {
        let fixture2 = Fixture()
        XCTAssertEqual(fixture.breadcrumb.hash, fixture2.breadcrumb.hash)
        
        let breadcrumb2 = fixture2.breadcrumb
        breadcrumb2.type = "other type"
        XCTAssertNotEqual(fixture.breadcrumb.hash, breadcrumb2.hash)
    }
    
    func testIsEqualToSelf() {
        XCTAssertEqual(fixture.breadcrumb, fixture.breadcrumb)
        XCTAssertTrue(fixture.breadcrumb.isEqual(to: fixture.breadcrumb))
    }
    
    func testIsNotEqualToOtherClass() {
        XCTAssertFalse(fixture.breadcrumb.isEqual(1))
    }
    
    func testIsNotEqualToNil() {
        XCTAssertFalse(fixture.breadcrumb.isEqual(nil))
    }
    
    func testIsNotEqualIfOriginDiffers() {
        let fixture2 = Fixture()
        fixture2.breadcrumb.origin = "origin2"
        XCTAssertNotEqual(fixture.breadcrumb, fixture2.breadcrumb)
    }

    func testIsEqualToOtherInstanceWithSameValues() {
        let fixture2 = Fixture()
        XCTAssertEqual(fixture.breadcrumb, fixture2.breadcrumb)
    }
    
    // swiftlint:disable no_breadcrumb_data_setter
    func testNotIsEqual() {
        testIsNotEqual { breadcrumb in breadcrumb.level = SentryLevel.error }
        testIsNotEqual { breadcrumb in breadcrumb.category = "" }
        testIsNotEqual { breadcrumb in breadcrumb.timestamp = Date() }
        testIsNotEqual { breadcrumb in breadcrumb.type = "" }
        testIsNotEqual { breadcrumb in breadcrumb.origin = "" }
        testIsNotEqual { breadcrumb in breadcrumb.message = "" }
        testIsNotEqual { breadcrumb in breadcrumb.data?.keys.forEach { breadcrumb.setData(value: nil, key: $0) } }
    }
    // swiftlint:enable no_breadcrumb_data_setter
    
    private func testIsNotEqual(block: (Breadcrumb) -> Void ) {
        let breadcrumb = Fixture().breadcrumb
        block(breadcrumb)
        XCTAssertNotEqual(fixture.breadcrumb, breadcrumb)
    }
    
    // swiftlint:disable no_breadcrumb_data_setter
    func testSerialize() {
        let crumb = fixture.breadcrumb
        let actual = crumb.serialize()

        // Changing the original doesn't modify the serialized
        crumb.level = SentryLevel.debug
        crumb.timestamp = nil
        crumb.category = ""
        crumb.type = ""
        crumb.origin = ""
        crumb.message = ""
        crumb.data?.keys.forEach { crumb.setData(value: nil, key: $0) }

        XCTAssertEqual("info", actual["level"] as? String)
        XCTAssertEqual(fixture.dateAs8601String, actual["timestamp"] as? String)
        XCTAssertEqual(fixture.category, actual["category"] as? String)
        XCTAssertEqual(fixture.type, actual["type"] as? String)
        XCTAssertEqual(fixture.origin, actual["origin"] as? String)
        XCTAssertEqual(fixture.message, actual["message"] as? String)
        XCTAssertEqual(["some": ["data": "data", "date": fixture.dateAs8601String]], actual["data"] as? Dictionary)
    }
    // swiftlint:enable no_breadcrumb_data_setter

    func testSerialize_whenDataIsEmpty_shouldOmitData() {
        let crumb = Breadcrumb(level: .info, category: "test", data: [:])

        let actual = crumb.serialize()

        XCTAssertNil(actual["data"])
    }

    func testSerialize_whenDataIsNil_shouldOmitData() {
        let crumb = Breadcrumb(level: .info, category: "test")

        let actual = crumb.serialize()

        XCTAssertNil(actual["data"])
    }

    func testDescription() {
        let crumb = fixture.breadcrumb
        let actual = crumb.description
        
        let serialaziedString = NSString(format: "<SentryBreadcrumb: %p, %@>", crumb, crumb.serialize())
        
        XCTAssertEqual(serialaziedString, actual as NSString)
    }
    
    func testDecode_WithAllProperties() throws {
        // Arrange
        let crumb = fixture.breadcrumb
        let actual = crumb.serialize()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as BreadcrumbDecodable?)
        
        // Assert
        XCTAssertEqual(crumb.level, decoded.level)
        XCTAssertEqual(crumb.category, decoded.category)
        XCTAssertEqual(crumb.timestamp, decoded.timestamp)
        XCTAssertEqual(crumb.type, decoded.type)
        XCTAssertEqual(crumb.message, decoded.message)
        
        let crumbData = try XCTUnwrap(crumb.data as? NSDictionary)
        let decodedData = try XCTUnwrap(decoded.data as? NSDictionary)

        XCTAssertEqual(crumbData, decodedData)
        XCTAssertEqual(crumb.origin, decoded.origin)
    }

    func testDecode_WithAllPropertiesNil() throws {
        // Arrange
        let crumb = Breadcrumb()
        crumb.timestamp = fixture.date
        let actual = crumb.serialize()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as BreadcrumbDecodable?)
        
        // Assert
        XCTAssertEqual(crumb, decoded)
    }

    // MARK: - Thread Safety

    // swiftlint:disable no_breadcrumb_data_setter
    func testSerialize_whenPropertiesMutatedConcurrently_shouldNotCrash() {
        let breadcrumb = Breadcrumb(level: .info, category: "test")
        breadcrumb.message = "initial"
        (["key": "value"] as [String: Any]).forEach { breadcrumb.setData(value: $0.value, key: $0.key) }

        testConcurrentModifications(asyncWorkItems: 10, writeLoopCount: 1_000) { i in
            breadcrumb.message = "message \(i)"
            (["key\(i % 10)": "value\(i)"] as [String: Any]).forEach { breadcrumb.setData(value: $0.value, key: $0.key) }
            breadcrumb.category = "cat\(i % 10)"
            breadcrumb.type = "type\(i % 10)"
            _ = breadcrumb.serialize()
        }
    }
    // swiftlint:enable no_breadcrumb_data_setter

    func testData_whenReadOnly_shouldNotExposeWholeDictionarySetter() {
        // -- Arrange --
        let breadcrumb = Breadcrumb()
        let dataKeyPath: KeyPath<Breadcrumb, [String: Any]?> = \.data

        // -- Assert --
        XCTAssertFalse(breadcrumb.responds(to: NSSelectorFromString("setData:")))
        XCTAssertFalse(dataKeyPath is ReferenceWritableKeyPath<Breadcrumb, [String: Any]?>)
    }

    // MARK: - setData(value:key:)

    func testSetDataValueForKey_whenDataIsNil_createsDictionary() {
        let breadcrumb = Breadcrumb(level: .info, category: "test")

        breadcrumb.setData(value: "wifi", key: "connectivity")

        XCTAssertEqual(breadcrumb.data?["connectivity"] as? String, "wifi")
    }

    func testSetDataValueForKey_whenDataExists_mergesWithoutRemovingOtherKeys() {
        let breadcrumb = Breadcrumb(level: .info, category: "test")
        breadcrumb.setData(value: "value", key: "existing")

        breadcrumb.setData(value: "wifi", key: "connectivity")

        XCTAssertEqual(breadcrumb.data?["existing"] as? String, "value")
        XCTAssertEqual(breadcrumb.data?["connectivity"] as? String, "wifi")
    }

    func testSetDataValueForKey_whenValueIsNil_removesKey() {
        let breadcrumb = Breadcrumb(level: .info, category: "test")
        breadcrumb.setData(value: "value", key: "key")
        breadcrumb.setData(value: "kept", key: "other")

        breadcrumb.setData(value: nil, key: "key")

        XCTAssertNil(breadcrumb.data?["key"])
        XCTAssertEqual(breadcrumb.data?["other"] as? String, "kept")
    }

    func testSetDataValueForKey_whenValueIsNilAndDataIsNil_keepsDataNil() {
        let breadcrumb = Breadcrumb(level: .info, category: "test")

        breadcrumb.setData(value: nil, key: "key")

        XCTAssertNil(breadcrumb.data)
    }

    func testSetDataValueForKey_whenCalledConcurrently_shouldNotCrash() {
        let breadcrumb = Breadcrumb(level: .info, category: "test")

        testConcurrentModifications(asyncWorkItems: 10, writeLoopCount: 1_000) { i in
            breadcrumb.setData(value: "value\(i)", key: "key\(i % 10)")
            _ = breadcrumb.serialize()
        }
    }

    // swiftlint:disable no_breadcrumb_data_setter

    // swiftlint:enable no_breadcrumb_data_setter

    // MARK: - Snapshot Copy

    // swiftlint:disable no_breadcrumb_data_setter
    func testSnapshotCopy_copiesAllProperties() {
        let original = Breadcrumb(level: .error, category: "navigation")
        original.timestamp = Date(timeIntervalSince1970: 42)
        original.type = "http"
        original.message = "clicked button"
        original.origin = "flutter"
        (["url": "https://example.com", "nested": ["a": 1]] as [String: Any]).forEach { original.setData(value: $0.value, key: $0.key) }

        let snapshot = original.snapshotCopy()

        XCTAssertEqual(snapshot.level, .error)
        XCTAssertEqual(snapshot.category, "navigation")
        XCTAssertEqual(snapshot.timestamp, Date(timeIntervalSince1970: 42))
        XCTAssertEqual(snapshot.type, "http")
        XCTAssertEqual(snapshot.message, "clicked button")
        XCTAssertEqual(snapshot.origin, "flutter")
        XCTAssertEqual(snapshot.data?["url"] as? String, "https://example.com")
        let nested = snapshot.data?["nested"] as? [String: Any]
        XCTAssertEqual(nested?["a"] as? Int, 1)
    }

    func testSnapshotCopy_isIndependentOfOriginal() {
        let original = Breadcrumb(level: .info, category: "ui")
        original.message = "before"
        (["key": "before"] as [String: Any]).forEach { original.setData(value: $0.value, key: $0.key) }

        let snapshot = original.snapshotCopy()

        original.level = .error
        original.category = "changed"
        original.message = "after"
        (["key": "after"] as [String: Any]).forEach { original.setData(value: $0.value, key: $0.key) }

        XCTAssertEqual(snapshot.level, .info)
        XCTAssertEqual(snapshot.category, "ui")
        XCTAssertEqual(snapshot.message, "before")
        XCTAssertEqual(snapshot.data?["key"] as? String, "before")
    }
    // swiftlint:enable no_breadcrumb_data_setter

    func testSnapshotCopy_isDifferentInstance() {
        let original = Breadcrumb(level: .info, category: "test")
        let snapshot = original.snapshotCopy()

        XCTAssertFalse(original === snapshot)
    }

    func testInitWithDictionary_whenCategoryIsMissing_shouldUseDefault() {
        // -- Arrange --
        let dictionary: [String: Any] = [:]

        // -- Act --
        let breadcrumb = Breadcrumb(dictionary: dictionary)

        // -- Assert --
        XCTAssertEqual(breadcrumb.category, "default")
        XCTAssertEqual(breadcrumb.level, SentryLevel.none)
        XCTAssertNil(breadcrumb.timestamp)
        XCTAssertNil(breadcrumb.type)
        XCTAssertNil(breadcrumb.message)
        XCTAssertNil(breadcrumb.origin)
        XCTAssertNil(breadcrumb.data)
    }

    func testInitWithDictionary_whenCategoryIsNotAString_shouldUseDefault() {
        // -- Arrange --
        let dictionary: [String: Any] = ["category": 1, "level": "warning"]

        // -- Act --
        let breadcrumb = Breadcrumb(dictionary: dictionary)

        // -- Assert --
        XCTAssertEqual(breadcrumb.category, "default")
        XCTAssertEqual(breadcrumb.level, SentryLevel.warning)
    }

    func testSetDataValueForKey_whenRemovingLastKey_shouldKeepEmptyDictionary() {
        // -- Arrange --
        let breadcrumb = Breadcrumb(level: .info, category: "test")
        breadcrumb.setData(value: "value", key: "key")

        // -- Act --
        breadcrumb.setData(value: nil, key: "key")

        // -- Assert --
        XCTAssertEqual(breadcrumb.data?.isEmpty, true)
    }

    func testSerialize_whenAttachedToEvent_shouldBeIncluded() {
        // -- Arrange --
        let event = Event(level: .info)
        event.breadcrumbs = [fixture.breadcrumb]

        // -- Act --
        let serialized = event.serialize()

        // -- Assert --
        let crumbs = serialized["breadcrumbs"] as? [[String: Any]]
        XCTAssertEqual(crumbs?.count, 1)
        XCTAssertEqual(crumbs?.first?["category"] as? String, fixture.category)
        XCTAssertEqual(crumbs?.first?["message"] as? String, fixture.message)
    }
}
