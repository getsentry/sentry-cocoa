import Sentry

// Always available: the Swift SDK, re-exported by the `Sentry` umbrella.
print("Swift SDK enabled:", SentrySDK.isEnabled)
print("Module-qualified name resolves:", Sentry.SentrySDK.self)
print("Runtime type name:", String(reflecting: SentrySDK.self))

#if POC_USE_OBJC
// Only available when the Sentry dependency enables the ObjC trait.
print("ObjC wrapper enabled:", SentryObjCSDK.isEnabled, SentryObjCOptions.self)
#endif
