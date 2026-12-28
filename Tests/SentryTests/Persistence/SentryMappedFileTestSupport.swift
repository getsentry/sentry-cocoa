@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

extension XCTestCase {
    func makeMappedTestDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock {
            try FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    func makeMappedTestHangStore() throws -> SentryDefaultHangCollectionStore {
        let options = Options()
        options.cacheDirectoryPath = try makeMappedTestDirectory().path
        options.dsn = TestConstants.dsnForTestCase(type: type(of: self))
        let fileManager = try SentryFileManager(options: options, dateProvider: TestCurrentDateProvider(), dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
        return SentryDefaultHangCollectionStore(fileManager: fileManager)
    }
}

/// Test fixtures specify binary words independently of the SDK's mapped byte codec.
func mappedTestWords(_ words: UInt64...) -> Data {
    var data = Data()
    for word in words {
        withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
}
