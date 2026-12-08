@_spi(Private) @testable import Sentry
import Foundation
import XCTest

final class SentryKSCrashReportMetadataReaderTests: XCTestCase {
    private let runID = "7cc732ad-31d4-48b4-9b04-13375ed74f6d"

    func testIsStartupCrash_whenLargeReportsShareARun_shouldClassifyFromHeadersAndReuseStartTime() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        let sidecar = try writeSystemSidecar(in: directory)
        let payload = String(repeating: "x", count: 1_048_576)
        try writeReport(reportID: 1, contents: """
            {"report":\(header(timestamp: "1700000002000999")),"payload":"\(payload)"}
            """, in: directory)
        try writeReport(reportID: 2, contents: """
            {"report":\(header(timestamp: "1700000002001000")),"payload":"\(payload)"}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
        try FileManager.default.removeItem(at: sidecar)
        XCTAssertEqual(sut.isStartupCrash(reportID: 2), false)
    }

    func testIsStartupCrash_whenHeaderTimestampIsAnISOString_shouldClassifyFromMetadata() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        try writeSystemSidecar(in: directory)
        try writeReport(reportID: 1, contents: """
            {"report":\(header(timestamp: #""2023-11-14T22:13:22.000999Z""#))}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
    }

    func testIsStartupCrash_whenTopLevelHeaderIsOutsidePrefix_shouldFallBack() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        try writeSystemSidecar(in: directory)
        let reportHeader = header(timestamp: "1700000002000999")
        try writeReport(reportID: 1, contents: """
            {"recrash_report":{"report":\(reportHeader),"padding":"\(String(repeating: "x", count: 512))"},"report":\(reportHeader)}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertNil(sut.isStartupCrash(reportID: 1))
    }

    func testIsStartupCrash_whenNestedReportPrecedesTopLevelReport_shouldUseTopLevelTimestamp() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        try writeSystemSidecar(in: directory)
        try writeReport(reportID: 1, contents: """
            {"other":{"report":\(header(timestamp: "1700000004000000"))},"report":\(header(timestamp: "1700000002000999"))}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
    }

    func testIsStartupCrash_whenHeaderIsIncompleteOrSystemSidecarIsMissing_shouldFallBack() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        let reportHeader = header(timestamp: "1700000002000999")
        try writeReport(reportID: 1, contents: "{\"report\":\(reportHeader.dropLast())", in: directory)
        try writeReport(reportID: 2, contents: "{\"report\":\(reportHeader)}", in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertNil(sut.isStartupCrash(reportID: 2))
        try writeSystemSidecar(in: directory)
        XCTAssertNil(sut.isStartupCrash(reportID: 1))
    }

    private func header(timestamp: String) -> String {
        """
        {"version":"3.9.0","id":"44a5e5ad-03aa-4ba2-975c-f1749b01bb43","process_name":null,"timestamp":\(timestamp),"type":"standard","run_id":"\(runID)","monitor_id":"Signal"}
        """
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func makeReader(_ directory: URL) -> SentryKSCrash.ReportMetadataReader {
        .init(reportsPath: directory.path, appName: "Sentry", runSidecarsPath: directory.path)
    }

    private func writeReport(reportID: Int64, contents: String, in directory: URL) throws {
        let filename = String(format: "Sentry-report-%016llx.json", UInt64(reportID))
        try Data(contents.utf8).write(to: directory.appendingPathComponent(filename))
    }

    @discardableResult
    private func writeSystemSidecar(in directory: URL) throws -> URL {
        let runDirectory = directory.appendingPathComponent(runID)
        try FileManager.default.createDirectory(at: runDirectory, withIntermediateDirectories: false)
        let sidecar = runDirectory.appendingPathComponent("System.ksscr")
        // KSCrash 2.6.1 System sidecar v1, initialized at 2023-11-14 22:13:20 UTC.
        var bytes = Data(repeating: 0, count: 2_984)
        bytes.replaceSubrange(0..<5, with: [0x73, 0x79, 0x73, 0x6B, 1])
        let wallTime: UInt64 = 1_700_000_000_000_000_000
        bytes.replaceSubrange(2_968..<2_976, with: withUnsafeBytes(of: wallTime.littleEndian, Array.init))
        try bytes.write(to: sidecar)
        return sidecar
    }
}
