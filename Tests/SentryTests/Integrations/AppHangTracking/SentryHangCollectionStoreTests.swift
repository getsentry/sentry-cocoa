@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

final class SentryHangCollectionStoreTests: XCTestCase {
    private var fileManager: CollectionFileManager!
    private var store: SentryHangCollectionStore!

    private var rootDirectoryURL: URL {
        fileManager.getSentryPathAsURL().appendingPathComponent("hangs", isDirectory: true)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let cacheDirectoryURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock {
            try FileManager.default.removeItem(at: cacheDirectoryURL)
        }
        let options = Options()
        options.cacheDirectoryPath = cacheDirectoryURL.path
        options.dsn = TestConstants.dsnForTestCase(type: Self.self)
        let helper = try SentryFileManagerHelper(options: options)
        fileManager = CollectionFileManager(helper: helper, dateProvider: TestCurrentDateProvider(), dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
        store = SentryDefaultHangCollectionStore(fileManager: fileManager)
    }

    func testListCollectionIDs_whenNoCollectionsExist_shouldNotCreateStorage() {
        // -- Arrange --
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDirectoryURL.path))

        // -- Act --
        let collectionIDs = store.listCollectionIDs()

        // -- Assert --
        XCTAssertTrue(collectionIDs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDirectoryURL.path))
    }

    func testCreateDirectory_whenNewID_shouldCreateDiscoverableDirectoryInSDKCache() throws {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())

        // -- Act --
        let directoryURL = try store.createDirectory(for: collectionID)
        let reopenedStore = SentryDefaultHangCollectionStore(fileManager: fileManager)

        // -- Assert --
        XCTAssertEqual(directoryURL, rootDirectoryURL.appendingPathComponent(collectionID.rawValue.uuidString, isDirectory: true))
        XCTAssertEqual(reopenedStore.listCollectionIDs(), [collectionID])
    }

    func testCreateDirectory_whenSDKCacheWasRemoved_shouldRecreateParentDirectories() throws {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())
        fileManager.deleteAllFolders()

        // -- Act --
        let directoryURL = try store.createDirectory(for: collectionID)

        // -- Assert --
        XCTAssertEqual(directoryURL, rootDirectoryURL.appendingPathComponent(collectionID.rawValue.uuidString, isDirectory: true))
        XCTAssertEqual(try directoryURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, true)
    }

    func testCreateDirectory_whenIDAlreadyExists_shouldLeaveItsContentsUntouched() throws {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())
        let directoryURL = try store.createDirectory(for: collectionID)
        let metadataURL = directoryURL.appendingPathComponent("metadata.bin")
        let existingContents = Data([0x42])
        try existingContents.write(to: metadataURL)

        // -- Act & Assert --
        XCTAssertThrowsError(try store.createDirectory(for: collectionID))
        XCTAssertEqual(try Data(contentsOf: metadataURL), existingContents)
    }

    func testExistingDirectory_whenCollectionExists_shouldReturnItsURL() throws {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())
        let directoryURL = try store.createDirectory(for: collectionID)
        let reopenedStore = SentryDefaultHangCollectionStore(fileManager: fileManager)

        // -- Act --
        let foundURL = reopenedStore.existingDirectory(for: collectionID)

        // -- Assert --
        XCTAssertEqual(foundURL, directoryURL)
    }

    func testExistingDirectory_whenCollectionIsMissing_shouldNotCreateStorage() {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())

        // -- Act --
        let foundURL = store.existingDirectory(for: collectionID)

        // -- Assert --
        XCTAssertNil(foundURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDirectoryURL.path))
    }

    func testListCollectionIDs_whenRootContainsUnrelatedEntries_shouldOnlyReturnIDsOfCollectionDirectories() throws {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())
        let directoryURL = try store.createDirectory(for: collectionID)
        try FileManager.default.createDirectory(at: rootDirectoryURL.appendingPathComponent("unrelated"), withIntermediateDirectories: false)
        let lowercaseIDURL = rootDirectoryURL.appendingPathComponent("deadbeef-0000-4000-8000-000000000001", isDirectory: true)
        try FileManager.default.createDirectory(at: lowercaseIDURL, withIntermediateDirectories: false)
        try Data().write(to: rootDirectoryURL.appendingPathComponent(UUID().uuidString))
        try FileManager.default.createSymbolicLink(at: rootDirectoryURL.appendingPathComponent(UUID().uuidString), withDestinationURL: directoryURL)

        // -- Act --
        let collectionIDs = store.listCollectionIDs()

        // -- Assert --
        XCTAssertEqual(collectionIDs, [collectionID])
    }

    func testRemoveDirectory_whenOtherCollectionsExist_shouldOnlyRemoveRequestedCollection() throws {
        // -- Arrange --
        let deletedID = SentryHangPersistence.ID(rawValue: UUID())
        let retainedID = SentryHangPersistence.ID(rawValue: UUID())
        let directoryURL = try store.createDirectory(for: deletedID)
        try Data([0x42]).write(to: directoryURL.appendingPathComponent("metadata.bin"))
        let retainedURL = try store.createDirectory(for: retainedID)
        let retainedMetadataURL = retainedURL.appendingPathComponent("metadata.bin")
        let retainedContents = Data([0x43])
        try retainedContents.write(to: retainedMetadataURL)

        // -- Act --
        store.removeDirectory(for: deletedID)

        // -- Assert --
        XCTAssertFalse(FileManager.default.fileExists(atPath: directoryURL.path))
        XCTAssertEqual(store.listCollectionIDs(), [retainedID])
        XCTAssertEqual(try Data(contentsOf: retainedMetadataURL), retainedContents)
    }

    func testRemoveDirectory_whenCollectionIsMissing_shouldNotCreateStorage() {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())

        // -- Act --
        store.removeDirectory(for: collectionID)

        // -- Assert --
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDirectoryURL.path))
    }

#if DEBUG // Test support.
    func testCreateDirectory_whenRootIsAFile_shouldFailAndLogAnError() throws {
        // -- Arrange --
        let collectionID = SentryHangPersistence.ID(rawValue: UUID())
        try Data().write(to: URL(fileURLWithPath: rootDirectoryURL.path, isDirectory: false))
        let logOutput = captureDiagnostics()

        // -- Act & Assert --
        XCTAssertThrowsError(try store.createDirectory(for: collectionID))
        XCTAssertTrue(logOutput.loggedMessages.contains { $0.contains("[error]") && $0.contains("Failed to create hang collection \(collectionID)") })
    }

    func testListCollectionIDs_whenDirectoryDisappears_shouldSkipItAndLogAWarning() throws {
        // -- Arrange --
        let retainedID = SentryHangPersistence.ID(rawValue: UUID())
        let missingID = SentryHangPersistence.ID(rawValue: UUID())
        _ = try store.createDirectory(for: retainedID)
        fileManager.missingEntryName = missingID.rawValue.uuidString
        let logOutput = captureDiagnostics()

        // -- Act --
        let collectionIDs = store.listCollectionIDs()

        // -- Assert --
        XCTAssertEqual(collectionIDs, [retainedID])
        XCTAssertTrue(logOutput.loggedMessages.contains { $0.contains("[warning]") && $0.contains("Failed to inspect hang collection \(missingID)") })
    }

    private func captureDiagnostics() -> TestLogOutput {
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let oldOutput = SentrySDKLog.getLogOutput()
        addTeardownBlock {
            SentrySDKLog.configureLog(oldDebug, diagnosticLevel: oldLevel)
            SentrySDKLog.setOutput(oldOutput)
        }
        let logOutput = TestLogOutput(logsToConsole: false, thread: Thread.current)
        SentrySDKLog.configureLog(true, diagnosticLevel: .warning)
        SentrySDKLog.setLogOutput(logOutput)
        return logOutput
    }
#endif
}

private final class CollectionFileManager: SentryFileManager {
    var missingEntryName: String?

    override func allFilesInFolder(_ path: String) -> [String] {
        let entries = super.allFilesInFolder(path)
        guard let missingEntryName else { return entries }
        return entries + [missingEntryName]
    }
}
