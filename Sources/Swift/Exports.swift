// SwiftPM builds the public Objective-C headers separately. Keep them available through `import Sentry`.
#if canImport(SentryHeaders)
@_exported import SentryHeaders
#endif
