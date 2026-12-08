// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// This is required to identify the package manager used when installing sentry.
private enum SentryPackageManagerOption: UInt {
    case swiftPackageManager = 0
    case cocoaPods = 1
    case unknown = 2
}

// SwiftPM builds our XCFrameworks, but the resulting binary cannot identify its installer.
#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
private var SENTRY_PACKAGE_INFO: SentryPackageManagerOption = .swiftPackageManager
#elseif COCOAPODS
private var SENTRY_PACKAGE_INFO: SentryPackageManagerOption = .cocoaPods
#else
private var SENTRY_PACKAGE_INFO: SentryPackageManagerOption = .unknown
#endif

@objc
final class SentrySdkPackage: NSObject {

    private static func getSentrySDKPackageName(_ packageManager: SentryPackageManagerOption) -> String? {
        switch packageManager {
        case .swiftPackageManager:
            return "spm:getsentry/\(SentryMeta.sdkName)"
        case .cocoaPods:
            return "cocoapods:getsentry/\(SentryMeta.sdkName)"
        case .unknown:
            // We don't know if the user installed Sentry with Xcode, manually or Carthage using the prebuild xcframework
            return nil
        }
    }

    private static func getSentrySDKPackage(_ packageManager: SentryPackageManagerOption) -> [String: String]? {
        if packageManager == .unknown {
            return nil
        }

        guard let name = getSentrySDKPackageName(packageManager) else {
            return nil
         }

        return ["name": name, "version": SentryMeta.versionString]
    }

    static func global() -> [String: String]? {
        return getSentrySDKPackage(SENTRY_PACKAGE_INFO)
    }

    #if DEBUG // Test support.
    static func setPackageManager(_ manager: UInt) {
        SENTRY_PACKAGE_INFO = SentryPackageManagerOption(rawValue: manager) ?? .unknown
    }

    static func resetPackageManager() {
        SENTRY_PACKAGE_INFO = .unknown
    }
    #endif
}
// swiftlint:enable missing_docs
