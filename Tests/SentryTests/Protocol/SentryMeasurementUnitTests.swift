@_spi(Private) @testable import Sentry
import XCTest

final class SentryMeasurementUnitTests: XCTestCase {

    func testCustomUnit() {
        let unit = "custom"
        let sut = MeasurementUnit(unit: unit)
        
        XCTAssertEqual(unit, sut.unit)
    }
    
    func testNone_whenAccessed_shouldBeEmptyDurationUnit() {
        // -- Act --
        let sut = MeasurementUnit.none

        // -- Assert --
        XCTAssertEqual("", sut.unit)
        XCTAssertTrue(sut is MeasurementUnitDuration)
    }

    func testCopy_whenBaseUnit_shouldPreserveTypeAndCreateNewIdentity() throws {
        // -- Arrange --
        let unit = "custom"
        let original = MeasurementUnit(unit: unit)

        // -- Act --
        let sut = try XCTUnwrap(original.copy() as? MeasurementUnit)

        // -- Assert --
        XCTAssertEqual(unit, sut.unit)
        XCTAssertEqual(ObjectIdentifier(type(of: original)), ObjectIdentifier(type(of: sut)))
        XCTAssertFalse(original === sut)
    }

    func testCopy_whenDurationUnit_shouldPreserveTypeAndCreateNewIdentity() throws {
        // -- Arrange --
        let unit = "custom"
        let original = MeasurementUnitDuration(unit: unit)

        // -- Act --
        let sut = try XCTUnwrap(original.copy() as? MeasurementUnitDuration)

        // -- Assert --
        XCTAssertEqual(unit, sut.unit)
        XCTAssertEqual(ObjectIdentifier(type(of: original)), ObjectIdentifier(type(of: sut)))
        XCTAssertFalse(original === sut)
    }

    func testCopy_whenInformationUnit_shouldPreserveTypeAndCreateNewIdentity() throws {
        // -- Arrange --
        let unit = "custom"
        let original = MeasurementUnitInformation(unit: unit)

        // -- Act --
        let sut = try XCTUnwrap(original.copy() as? MeasurementUnitInformation)

        // -- Assert --
        XCTAssertEqual(unit, sut.unit)
        XCTAssertEqual(ObjectIdentifier(type(of: original)), ObjectIdentifier(type(of: sut)))
        XCTAssertFalse(original === sut)
    }

    func testCopy_whenFractionUnit_shouldPreserveTypeAndCreateNewIdentity() throws {
        // -- Arrange --
        let unit = "custom"
        let original = MeasurementUnitFraction(unit: unit)

        // -- Act --
        let sut = try XCTUnwrap(original.copy() as? MeasurementUnitFraction)

        // -- Assert --
        XCTAssertEqual(unit, sut.unit)
        XCTAssertEqual(ObjectIdentifier(type(of: original)), ObjectIdentifier(type(of: sut)))
        XCTAssertFalse(original === sut)
    }

    func testFactoryProperties_whenAccessedTwice_shouldReturnFreshInstances() {
        // -- Act --
        let firstNone = MeasurementUnit.none
        let secondNone = MeasurementUnit.none
        let firstDuration = MeasurementUnitDuration.second
        let secondDuration = MeasurementUnitDuration.second
        let firstInformation = MeasurementUnitInformation.byte
        let secondInformation = MeasurementUnitInformation.byte
        let firstFraction = MeasurementUnitFraction.percent
        let secondFraction = MeasurementUnitFraction.percent

        // -- Assert --
        XCTAssertFalse(firstNone === secondNone)
        XCTAssertFalse(firstDuration === secondDuration)
        XCTAssertFalse(firstInformation === secondInformation)
        XCTAssertFalse(firstFraction === secondFraction)
    }

    func testMeasurementUnitDuration() {
        XCTAssertEqual("nanosecond", MeasurementUnitDuration.nanosecond.unit)
        XCTAssertEqual("microsecond", MeasurementUnitDuration.microsecond.unit)
        XCTAssertEqual("millisecond", MeasurementUnitDuration.millisecond.unit)
        XCTAssertEqual("second", MeasurementUnitDuration.second.unit)
        XCTAssertEqual("minute", MeasurementUnitDuration.minute.unit)
        XCTAssertEqual("hour", MeasurementUnitDuration.hour.unit)
        XCTAssertEqual("day", MeasurementUnitDuration.day.unit)
        XCTAssertEqual("week", MeasurementUnitDuration.week.unit)
    }

    func testMeasurementUnitInformation() {
        XCTAssertEqual("bit", MeasurementUnitInformation.bit.unit)
        XCTAssertEqual("byte", MeasurementUnitInformation.byte.unit)
        XCTAssertEqual("kilobyte", MeasurementUnitInformation.kilobyte.unit)
        XCTAssertEqual("kibibyte", MeasurementUnitInformation.kibibyte.unit)
        XCTAssertEqual("megabyte", MeasurementUnitInformation.megabyte.unit)
        XCTAssertEqual("mebibyte", MeasurementUnitInformation.mebibyte.unit)
        XCTAssertEqual("gigabyte", MeasurementUnitInformation.gigabyte.unit)
        XCTAssertEqual("gibibyte", MeasurementUnitInformation.gibibyte.unit)
        XCTAssertEqual("terabyte", MeasurementUnitInformation.terabyte.unit)
        XCTAssertEqual("tebibyte", MeasurementUnitInformation.tebibyte.unit)
        XCTAssertEqual("petabyte", MeasurementUnitInformation.petabyte.unit)
        XCTAssertEqual("pebibyte", MeasurementUnitInformation.pebibyte.unit)
        XCTAssertEqual("exabyte", MeasurementUnitInformation.exabyte.unit)
        XCTAssertEqual("exbibyte", MeasurementUnitInformation.exbibyte.unit)
    }

    func testMeasurementUnitFraction() {
        XCTAssertEqual("ratio", MeasurementUnitFraction.ratio.unit)
        XCTAssertEqual("percent", MeasurementUnitFraction.percent.unit)
    }
}
