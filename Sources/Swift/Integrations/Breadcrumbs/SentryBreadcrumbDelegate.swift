#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

// swiftlint:disable missing_docs
@objc
@_spi(Private)
public protocol SentryBreadcrumbDelegate: NSObjectProtocol {
    @objc(addBreadcrumb:)
    func add(_ crumb: Breadcrumb)
}
// swiftlint:enable missing_docs
