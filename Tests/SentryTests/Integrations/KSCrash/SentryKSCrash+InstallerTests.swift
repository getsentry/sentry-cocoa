@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
internal import KSCrashRecording
import _SentryPrivate
import Foundation
import XCTest

final class SentryKSCrashInstallerTests: XCTestCase {
    func testSendAllReports_whenKSCrashRetainsAnotherStore_shouldPreserveAttachmentsInConfiguredPath() throws {
        // -- Arrange --
        let cacheDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: cacheDirectory) }
        let configuration = SentryKSCrash.Installer.Configuration(
            installPath: cacheDirectory.appendingPathComponent("Configured", isDirectory: true),
            appName: "TestApp",
            monitors: [],
            enableMemoryIntrospection: false,
            enableSwapCxaThrow: false,
            enableSwiftAsyncStackTraces: false,
            managedRuntimeBuild: false
        )
        let storeConfiguration = SentryKSCrash.Installer.buildKSCrashConfiguration(from: configuration).reportStoreConfiguration
        storeConfiguration.reportsPath = cacheDirectory.appendingPathComponent("Original/Reports", isDirectory: true).path
        let store = try CrashReportStore(configuration: storeConfiguration)
        let payloadDirectory = configuration.installPath
            .appendingPathComponent("SentryAttachments", isDirectory: true)
            .appendingPathComponent("0000000000000001", isDirectory: true)
        try FileManager.default.createDirectory(at: payloadDirectory, withIntermediateDirectories: true)
        let installer = SentryKSCrash.Installer(
            configuration: configuration,
            startupCrashFlush: SentryStartupCrashFlush(idleGate: SentryReplayRecoveryIdleGate()),
            getReportStore: { store }
        )
        let wasPersistenceEnabled = sentrykscrash_isReportPersistenceEnabled()
        defer { sentrykscrash_setReportPersistenceEnabled(wasPersistenceEnabled) }
        try installer.installCrashHandler(using: {
            throw NSError(domain: "KSCrashErrorDomain", code: 1)
        })
        let processor = SentryStoredCrashReportProcessor(
            inAppLogic: SentryInAppLogic(inAppIncludes: []),
            crashHandlerEventSource: SentryCrashHandlerEventSource(sink: TestEventSourceSink()),
            preserveCrashedSessionOnCaptureFailure: true
        )

        // -- Act --
        installer.sendAllReports(
            reportProcessor: processor,
            dispatchQueue: TestSentryDispatchQueueWrapper(),
            processingSession: SentryKSCrash.ReportProcessingSession()
        )

        // -- Assert --
        XCTAssertTrue(FileManager.default.fileExists(atPath: payloadDirectory.path))
    }
}
