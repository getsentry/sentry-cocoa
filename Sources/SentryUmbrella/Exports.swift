// POC(COCOA-1427): `import Sentry` follows the package traits.
@_exported import SentrySwift

#if SENTRY_OBJC_TRAIT
@_exported import SentryObjC
#endif
