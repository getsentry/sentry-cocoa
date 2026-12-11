@_spi(Private) @testable import Sentry
import _SentryPrivate
import Foundation
import XCTest

final class SentryKSCrashReportMetadataReaderTests: XCTestCase {
    private let runID = "7cc732ad-31d4-48b4-9b04-13375ed74f6d"
    private let systemContext: [AnyHashable: Any] = ["process_start_wall_clock_ns": 1_700_000_000_000_000_000 as Int64]

    func testIsStartupCrash_whenLargeReportsShareARun_shouldClassifyFromHeadersAndReuseStartTime() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        let payload = String(repeating: "x", count: 1_048_576)
        try writeReport(reportID: 1, contents: """
            {"report":\(header(timestamp: "1700000002000999")),"payload":"\(payload)"}
            """, in: directory)
        try writeReport(reportID: 2, contents: """
            {"report":\(header(timestamp: "1700000002001000")),"payload":"\(payload)"}
            """, in: directory)
        var sidecarPaths: [String] = []
        var sut = makeReader(directory) { [systemContext] path in
            sidecarPaths.append(path)
            return systemContext
        }

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
        XCTAssertEqual(sut.isStartupCrash(reportID: 2), false)
        XCTAssertEqual(sidecarPaths, ["\(directory.path)/\(runID)/System.ksscr"])
    }

    func testIsStartupCrash_whenHeaderTimestampIsAnISOString_shouldClassifyFromMetadata() throws {
        // -- Arrange --
        let directory = try makeDirectory()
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
        try writeReport(reportID: 1, contents: """
            {"report":\(header(timestamp: "1700000002", version: "3.2.0"))}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
    }

    func testIsStartupCrash_whenSystemMetadataUsesAppStartTime_shouldClassifyFromMetadata() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        try writeReport(reportID: 1, contents: "{\"report\":\(header(timestamp: "1700000001000000"))}", in: directory)
        var sut = makeReader(directory) { _ in ["app_start_time": "2023-11-14T22:13:20Z"] }

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
    }

    func testIsStartupCrash_whenTopLevelHeaderIsOutsidePrefix_shouldFallBack() throws {
        // -- Arrange --
        let directory = try makeDirectory()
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
        try writeReport(reportID: 1, contents: """
            {"other":{"report":\(header(timestamp: "1700000004000000"))},"report":\(header(timestamp: "1700000002000999"))}
            """, in: directory)
        var sut = makeReader(directory)

        // -- Act & Assert --
        XCTAssertEqual(sut.isStartupCrash(reportID: 1), true)
    }

    func testIsStartupCrash_whenHeaderIsIncompleteOrSystemSidecarIsMissing_shouldReturnNil() throws {
        // -- Arrange --
        let directory = try makeDirectory()
        let reportHeader = header(timestamp: "1700000002000999")
        try writeReport(reportID: 1, contents: "{\"report\":\(reportHeader.dropLast())", in: directory)
        try writeReport(reportID: 2, contents: "{\"report\":\(reportHeader)}", in: directory)
        try writeReport(reportID: 3, contents: "{\"report\":\(reportHeader)}", in: directory)
        var sidecarReadCount = 0
        var sut = makeReader(directory) { _ in
            sidecarReadCount += 1
            return nil
        }

        // -- Act & Assert --
        XCTAssertNil(sut.isStartupCrash(reportID: 1))
        XCTAssertEqual(sidecarReadCount, 0)
        XCTAssertNil(sut.isStartupCrash(reportID: 2))
        XCTAssertNil(sut.isStartupCrash(reportID: 3))
        XCTAssertEqual(sidecarReadCount, 1)
    }

    func testStartupCrashClassifier_whenRecrashHeaderIsOutsidePrefix_shouldPrioritizeFromFullReport() throws {
        // -- Arrange --
        let (installer, reportsPath) = try makeInstallerWithStoredReportMetadata()
        let reportHeader = header(timestamp: #""2023-11-14T22:13:21Z""#)
        let recrash = """
            {"recrash_report":{"report":\(reportHeader),"padding":"\(String(repeating: "x", count: 512))"},
             "report":\(reportHeader),"system":{"process_start_wall_clock_ns":1700000000000000000}}
            """
        try writeReport(reportID: 3, contents: recrash, in: reportsPath)
        let decodedRecrash = try JSONSerialization.jsonObject(with: Data(recrash.utf8))
        let fullReport = try XCTUnwrap(decodedRecrash as? [AnyHashable: Any])
        let wasPersistenceEnabled = sentrykscrash_isReportPersistenceEnabled()
        defer { sentrykscrash_setReportPersistenceEnabled(wasPersistenceEnabled) }
        try installer.installCrashHandler(using: {})
        var sidecarReadCount = 0
        var fullReportReads: [Int64] = []
        let classify = installer.startupCrashClassifier(
            readFullReport: { reportID in
                fullReportReads.append(reportID)
                return reportID == 3 ? fullReport : nil
            },
            readSystemContext: { [systemContext] _ in
                sidecarReadCount += 1
                return systemContext
            }
        )

        // -- Act --
        let classifications = [1, 2, 3, 4].map(classify)

        // -- Assert --
        XCTAssertEqual(classifications, [true, false, true, false])
        XCTAssertEqual(fullReportReads, [3, 4])
        XCTAssertEqual(sidecarReadCount, 1)
    }

    func testStartupCrashClassifier_whenKSCrashKeepsItsOriginalStore_shouldClassifyFromFullReport() throws {
        // -- Arrange --
        let (installer, _) = try makeInstallerWithStoredReportMetadata()
        let wasPersistenceEnabled = sentrykscrash_isReportPersistenceEnabled()
        defer { sentrykscrash_setReportPersistenceEnabled(wasPersistenceEnabled) }
        try installer.installCrashHandler(using: {
            throw NSError(domain: "KSCrashErrorDomain", code: 1)
        })
        let classify = installer.startupCrashClassifier(
            readFullReport: { [systemContext] reportID in
                XCTAssertEqual(reportID, 2)
                return ["report": ["timestamp": "2023-11-14T22:13:21Z"], "system": systemContext]
            },
            readSystemContext: { _ in
                XCTFail("The new store's sidecar should not be read")
                return nil
            }
        )

        // -- Act --
        let isStartupCrash = classify(2)

        // -- Assert --
        XCTAssertTrue(isStartupCrash)
    }

    private func makeInstallerWithStoredReportMetadata() throws -> (SentryKSCrash.Installer, URL) {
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
        try writeReport(reportID: 1, contents: "{\"report\":\(header(timestamp: "1700000001000000"))}", in: configuration.reportsPath)
        try writeReport(reportID: 2, contents: "{\"report\":\(header(timestamp: "1700000003000000"))}", in: configuration.reportsPath)
        return (installer, configuration.reportsPath)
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

    private func makeReader(
        _ directory: URL,
        readSystemContext: ((String) -> [AnyHashable: Any]?)? = nil
    ) -> SentryKSCrash.ReportMetadataReader {
        .init(
            reportsPath: directory.path,
            appName: "Sentry",
            runSidecarsPath: directory.path,
            readSystemContext: readSystemContext ?? { [systemContext] _ in systemContext }
        )
    }

    private func writeReport(reportID: Int64, contents: String, in directory: URL) throws {
        let filename = String(format: "Sentry-report-%016llx.json", UInt64(reportID))
        try Data(contents.utf8).write(to: directory.appendingPathComponent(filename))
    }
}
