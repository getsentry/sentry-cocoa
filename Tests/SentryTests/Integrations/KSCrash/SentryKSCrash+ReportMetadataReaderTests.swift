@_spi(Private) @testable import Sentry
import _SentryPrivate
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

    func testIsStartupCrash_whenOlderReportUsesSeconds_shouldClassifyFromMetadata() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        try writeSystemSidecar(in: directory)
        try writeReport(reportID: 1, contents: """
            {"report":\(header(timestamp: "1700000002", version: "3.2.0"))}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
    }

    func testIsStartupCrash_whenSidecarVersionIsUnsupported_shouldFallBack() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        try writeSystemSidecar(in: directory, version: 2)
        try writeReport(reportID: 1, contents: "{\"report\":\(header(timestamp: "1700000001000000"))}", in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertNil(sut.isStartupCrash(reportID: 1))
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

    func testStartupCrashClassifier_whenConfiguredStoreIsActive_shouldReadFullReportsOnlyOnMetadataMiss() throws {
        // -- Arrange --
        let installer = try makeInstallerWithStoredReportMetadata()
        let wasPersistenceEnabled = sentrykscrash_isReportPersistenceEnabled()
        defer { sentrykscrash_setReportPersistenceEnabled(wasPersistenceEnabled) }
        try installer.installCrashHandler(using: {})
        var fullReads: [Int64] = []
        let classify = installer.startupCrashClassifier { reportID in
            fullReads.append(reportID)
            return reportID == 3 ? [
                "report": ["timestamp": "2023-11-14T22:13:21Z"],
                "system": ["process_start_wall_clock_ns": 1_700_000_000_000_000_000 as Int64]
            ] : nil
        }

        // -- Act --
        let classifications = [1, 2, 3, 4].map(classify)

        // -- Assert --
        XCTAssertEqual(classifications, [true, false, true, false])
        XCTAssertEqual(fullReads, [3, 4])
    }

    func testStartupCrashClassifier_whenKSCrashKeepsItsOriginalStore_shouldIgnoreMetadataFromNewStore() throws {
        // -- Arrange --
        let installer = try makeInstallerWithStoredReportMetadata()
        let wasPersistenceEnabled = sentrykscrash_isReportPersistenceEnabled()
        defer { sentrykscrash_setReportPersistenceEnabled(wasPersistenceEnabled) }
        try installer.installCrashHandler(using: {
            throw NSError(domain: "KSCrashErrorDomain", code: 1)
        })
        var fullReads: [Int64] = []
        let classify = installer.startupCrashClassifier { reportID in
            fullReads.append(reportID)
            return nil
        }

        // -- Act --
        let isStartupCrash = classify(1)

        // -- Assert --
        XCTAssertFalse(isStartupCrash)
        XCTAssertEqual(fullReads, [1])
    }

    private func makeInstallerWithStoredReportMetadata() throws -> SentryKSCrash.Installer {
        let configuration = SentryKSCrash.Installer.Configuration(
            installPath: try makeDirectory(),
            appName: "Sentry",
            monitors: [],
            enableMemoryIntrospection: false,
            enableSwapCxaThrow: false,
            enableSwiftAsyncStackTraces: false,
            managedRuntimeBuild: false
        )
        let installer = SentryKSCrash.Installer(
            configuration: configuration,
            startupCrashFlush: SentryStartupCrashFlush(idleGate: SentryReplayRecoveryIdleGate())
        )
        try FileManager.default.createDirectory(at: configuration.reportsPath, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: configuration.runSidecarsPath, withIntermediateDirectories: false)
        try writeSystemSidecar(in: configuration.runSidecarsPath)
        try writeReport(reportID: 1, contents: "{\"report\":\(header(timestamp: "1700000001000000"))}", in: configuration.reportsPath)
        try writeReport(reportID: 2, contents: "{\"report\":\(header(timestamp: "1700000003000000"))}", in: configuration.reportsPath)
        return installer
    }

    private func header(timestamp: String, version: String = "3.9.0") -> String {
        """
        {"version":"\(version)","id":"44a5e5ad-03aa-4ba2-975c-f1749b01bb43","process_name":null,"timestamp":\(timestamp),"type":"standard","run_id":"\(runID)","monitor_id":"Signal"}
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
    private func writeSystemSidecar(in directory: URL, version: UInt8 = 1) throws -> URL {
        let runDirectory = directory.appendingPathComponent(runID)
        try FileManager.default.createDirectory(at: runDirectory, withIntermediateDirectories: false)
        let sidecar = runDirectory.appendingPathComponent("System.ksscr")
        // KSCrash 2.6.1 System sidecar v1, initialized at 2023-11-14 22:13:20 UTC.
        var bytes = Data(repeating: 0, count: 2_984)
        bytes.replaceSubrange(0..<5, with: [0x73, 0x79, 0x73, 0x6B, version])
        let wallTime: UInt64 = 1_700_000_000_000_000_000
        bytes.replaceSubrange(2_968..<2_976, with: withUnsafeBytes(of: wallTime.littleEndian, Array.init))
        try bytes.write(to: sidecar)
        return sidecar
    }
}
