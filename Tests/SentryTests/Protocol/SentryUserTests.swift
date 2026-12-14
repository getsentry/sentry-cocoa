@_spi(Private) @testable import Sentry
import XCTest

class SentryUserTests: XCTestCase {

    func testInitWithDictionary() {
        let dict: [String: Any] = [
            "id": "fixture-id",
            "email": "fixture-email",
            "username": "fixture-username",
            "ip_address": "fixture-ip_address",
            "data": [
                "fixture-key": "fixture-value"
            ],
            "geo": [
                "city": "San Francisco",
                "country_code": "US",
                "region": "California"
            ],
            "foo": "bar" // Unknown
        ]
        let user = SentrySDK.internal.user.fromDictionary(dict)

        XCTAssertEqual(user.userId, "fixture-id")
        XCTAssertEqual(user.email, "fixture-email")
        XCTAssertEqual(user.username, "fixture-username")
        XCTAssertEqual(user.ipAddress, "fixture-ip_address")
        XCTAssertEqual(user.data?["fixture-key"] as? String, "fixture-value")
        XCTAssertEqual(user.geo?.city, "San Francisco")
        XCTAssertEqual(user.geo?.countryCode, "US")
        XCTAssertEqual(user.geo?.region, "California")
        XCTAssertEqual(user.value(forKey: "unknown") as? NSDictionary, ["foo": "bar"])
    }

    func testInitWithDictionary_GeoRoundTrip() {
        let dict: [String: Any] = [
            "id": "user-1",
            "geo": [
                "city": "San Francisco",
                "country_code": "US",
                "region": "California"
            ]
        ]
        let user = SentrySDK.internal.user.fromDictionary(dict)
        let serialized = user.serialize()

        let geo = serialized["geo"] as? [String: Any]
        XCTAssertEqual(geo?["city"] as? String, "San Francisco")
        XCTAssertEqual(geo?["country_code"] as? String, "US")
        XCTAssertEqual(geo?["region"] as? String, "California")
        XCTAssertNil(serialized["unknown"])
    }
    
    func testSerializationWithAllProperties() throws {
        let user = try XCTUnwrap(TestData.user.copy() as? User)
        user.setValue(["some": "data"], forKey: "unknown")
        
        let actual = user.serialize()

        // Changing the original doesn't modify the serialized
        user.userId = ""
        user.email = ""
        user.username = ""
        user.ipAddress = ""
        user.name = ""
        user.geo = Geo()
        user.data?.removeAll()
        user.setValue(nil, forKey: "unknown")
        
        XCTAssertEqual(TestData.user.userId, actual["id"] as? String)
        XCTAssertEqual(TestData.user.email, actual["email"] as? String)
        XCTAssertEqual(TestData.user.username, actual["username"] as? String)
        XCTAssertEqual(TestData.user.ipAddress, actual["ip_address"] as? String)
        XCTAssertEqual(TestData.user.name, actual["name"] as? String)
        XCTAssertEqual(["some": ["data": "data", "date": TestData.timestampAs8601String]], actual["data"] as? Dictionary)
        XCTAssertEqual("data", actual["some"] as? String)
        
        let actualGeo = actual["geo"] as? [String: Any]
        XCTAssertEqual(TestData.user.geo?.city, actualGeo?["city"] as? String)
        XCTAssertEqual(TestData.user.geo?.countryCode, actualGeo?["country_code"] as? String)
        XCTAssertEqual(TestData.user.geo?.region, actualGeo?["region"] as? String)
    }
    
    func testSerializationWithOnlyId() {
        let user = User(userId: "someid")
        let actual = user.serialize()
        
        XCTAssertEqual(user.userId, actual["id"] as? String)
        XCTAssertEqual(1, actual.count)
    }
    
    func testSerializationWithoutId() {
        let user = User()
        let actual = user.serialize()

        XCTAssertNil(actual["id"] as? String)
    }
    
    func testDecode_WithAllProperties() throws {
        // Arrange
        let user = TestData.user
        let actual = user.serialize()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act
        let decoded = decodeFromJSONData(jsonData: data) as UserDecodable?
        
        // Assert
        XCTAssertEqual(user, decoded)
    }

    func testDecode_WithAllPropertiesNil() throws {
        // Arrange
        let user = User()
        let actual = user.serialize()
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: actual))
        
        // Act
        let decoded = decodeFromJSONData(jsonData: data) as UserDecodable?
        
        // Assert
        XCTAssertEqual(user, decoded)
    }
    
    func testHash() {
        XCTAssertEqual(TestData.user.hash, TestData.user.hash)
        
        let user2 = TestData.user
        user2.email = "some"
        XCTAssertNotEqual(TestData.user.hash, user2.hash)
    }
    
    func testIsEqualToSelf() {
        XCTAssertEqual(TestData.user, TestData.user)
        XCTAssertTrue(TestData.user.isEqual(to: TestData.user))
    }
    
    func testIsEqualTo_whenUserIsNil_shouldReturnFalse() {
        // -- Arrange --
        let user = TestData.user

        // -- Act --
        let result = user.isEqual(to: nil)

        // -- Assert --
        XCTAssertFalse(result)
    }

    func testIsNotEqualToOtherClass() {
        XCTAssertFalse(TestData.user.isEqual(1))
    }
    
    func testIsEqualToCopy() {
        XCTAssertEqual(TestData.user, try XCTUnwrap(TestData.user.copy() as? User))
    }
    
    func testNotIsEqual() throws {
        try testIsNotEqual { user in user.userId = "" }
        try testIsNotEqual { user in user.email = "" }
        try testIsNotEqual { user in user.username = "" }
        try testIsNotEqual { user in user.ipAddress = "" }
        try testIsNotEqual { user in user.name = "" }
        try testIsNotEqual { user in user.geo = Geo() }
        try testIsNotEqual { user in user.data?.removeAll() }
    }
    
    private func testIsNotEqual(block: (User) -> Void ) throws {
        let user = try XCTUnwrap(TestData.user.copy() as? User)
        block(user)
        XCTAssertNotEqual(TestData.user, user)
    }
    
    func testCopyWithZone_CopiesDeepCopy() throws {
        let user = TestData.user
        let copiedUser = try XCTUnwrap(user.copy() as? User)
        
        // Modifying the original does not change the copy
        user.userId = ""
        user.email = ""
        user.username = ""
        user.ipAddress = ""
        user.name = ""
        user.geo = Geo()
        user.data = [:]
        
        XCTAssertEqual(TestData.user, copiedUser)
    }
    
    func testModifyingFromMultipleThreads() throws {
        let queue = DispatchQueue(label: "SentryUserTests", qos: .userInteractive, attributes: [.concurrent, .initiallyInactive])
        
        let loopCount = 20
        let expectation = XCTestExpectation(description: "ModifyingFromMultipleThreads")
        expectation.expectedFulfillmentCount = loopCount
        expectation.assertForOverFulfill = true
        
        let user = try XCTUnwrap(TestData.user.copy() as? User)
        
        for i in 0..<loopCount {
            queue.async {
                
                // The number is kept small for the CI to not take to long.
                // If you really want to test this increase to 100_000 or so.
                for _ in 0...1_000 {
                    
                    // Simulate some real world modifications of the user
                    
                    user.userId = "\(i)"
                    
                    // Trigger is equal
                    user.isEqual(to: TestData.user)
                    user.serialize()
                    
                    user.serialize()
                    
                    user.email = "john@example.com"
                    user.username = "\(i)"
                    user.ipAddress = "\(i)"
                    user.name = "\(i)"
                    
                    user.geo?.city = "\(i)"
                    user.geo?.countryCode = "\(i)"
                    user.geo?.region = "\(i)"
                    
                    user.data?["\(i)"] = "\(i)"
                    
                    // Trigger hash
                    XCTAssertNotNil([user: user])
                }
                
                expectation.fulfill()
            }
        }
        
        queue.activate()
        wait(for: [expectation], timeout: 10.0)
    }

    func testInitWithDictionary_whenKnownFieldHasWrongType_shouldKeepItUnknown() {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "id": 12,
            "email": ["not": "a-string"],
            "data": "not-a-dictionary",
            "geo": "not-a-dictionary",
            "name": "Ada"
        ]

        // -- Act --
        let user = SentrySDK.internal.user.fromDictionary(dictionary)

        // -- Assert --
        XCTAssertNil(user.userId)
        XCTAssertNil(user.email)
        XCTAssertNil(user.data)
        XCTAssertNil(user.geo)
        XCTAssertNil(user.name)
        let unknown = user.value(forKey: "unknown") as? NSDictionary
        XCTAssertEqual(unknown?["id"] as? Int, 12)
        XCTAssertEqual((unknown?["email"] as? NSDictionary)?["not"] as? String, "a-string")
        XCTAssertEqual(unknown?["data"] as? String, "not-a-dictionary")
        XCTAssertEqual(unknown?["geo"] as? String, "not-a-dictionary")
        XCTAssertEqual(unknown?["name"] as? String, "Ada")
    }

    func testUnknown_whenCopiedComparedAndSerialized_shouldRoundTrip() throws {
        // -- Arrange --
        let user = SentrySDK.internal.user.fromDictionary(["id": "1", "foo": "bar"])

        // -- Act --
        let copy = try XCTUnwrap(user.copy() as? User)
        user.setValue(["foo": "changed"], forKey: "unknown")
        let serializedCopy = copy.serialize()

        // -- Assert --
        XCTAssertEqual(copy.value(forKey: "unknown") as? NSDictionary, ["foo": "bar"])
        XCTAssertNotEqual(user, copy)
        let same = SentrySDK.internal.user.fromDictionary(["id": "1", "foo": "bar"])
        let extraUnknown = SentrySDK.internal.user.fromDictionary(["id": "1", "foo": "bar", "baz": "qux"])
        XCTAssertEqual(copy.hash, same.hash)
        XCTAssertNotEqual(copy.hash, extraUnknown.hash)
        XCTAssertEqual(serializedCopy["id"] as? String, "1")
        XCTAssertEqual(serializedCopy["foo"] as? String, "bar")
        XCTAssertNil(serializedCopy["unknown"])
    }

    func testSerializeAndCopy_whenFieldsChange_shouldKeepIndependentSnapshots() throws {
        // -- Arrange --
        let user = try XCTUnwrap(TestData.user.copy() as? User)
        user.setValue(["kept": "value"], forKey: "unknown")

        // -- Act --
        let serialized = user.serialize()
        let copy = try XCTUnwrap(user.copy() as? User)
        user.userId = "changed"
        user.email = "changed@example.com"
        user.data = ["changed": "data"]
        user.geo = Geo()
        user.setValue(["kept": "changed"], forKey: "unknown")

        // -- Assert --
        XCTAssertEqual(serialized["id"] as? String, "id")
        XCTAssertEqual(serialized["email"] as? String, "user@sentry.io")
        XCTAssertEqual(serialized["kept"] as? String, "value")
        XCTAssertEqual(copy.userId, "id")
        XCTAssertEqual(copy.email, "user@sentry.io")
        XCTAssertEqual(copy.value(forKey: "unknown") as? NSDictionary, ["kept": "value"])
        XCTAssertNotEqual(copy.geo?.city, user.geo?.city)
    }

    func testDecode_whenUserHasAllProperties_shouldRemainAUserSubclass() throws {
        // -- Arrange --
        let data = try XCTUnwrap(SentrySerializationSwift.data(withJSONObject: TestData.user.serialize()))

        // -- Act --
        let decoded = try XCTUnwrap(decodeFromJSONData(jsonData: data) as UserDecodable?)
        let copy = try XCTUnwrap(decoded.copy() as? User)

        // -- Assert --
        XCTAssertEqual(TestData.user, decoded)
        XCTAssertEqual(decoded, copy)
        XCTAssertFalse(copy is UserDecodable)
    }
}
