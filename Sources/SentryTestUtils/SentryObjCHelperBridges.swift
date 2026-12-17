// Swift tests get both Swift and Objective-C helpers through SentryTestUtils.
@_exported import SentryTestUtilsObjC
@_spi(Private) import Sentry

extension SentryCrashStackEntryMapper {
    /// `mapAddress` comes back as `id` because the header is imported by Swift.
    public func mapAddress(_ address: UInt) -> Frame {
        let mapped = mapAddressObject(address)
        guard let frame = mapped as? Frame else {
            preconditionFailure(
                "mapAddressObject returned \(String(describing: type(of: mapped as Any)))"
            )
        }
        return frame
    }
}

// Clang modules cannot declare conformance to a Swift-owned protocol. SwiftPM knows both
// types belong to this package; Xcode treats them as foreign modules.
#if SWIFT_PACKAGE
@_spi(Private) extension SentryTestObjCRuntimeWrapper: SentryObjCRuntimeWrapper {}
#else
@_spi(Private) extension SentryTestObjCRuntimeWrapper: @retroactive SentryObjCRuntimeWrapper {}
#endif
