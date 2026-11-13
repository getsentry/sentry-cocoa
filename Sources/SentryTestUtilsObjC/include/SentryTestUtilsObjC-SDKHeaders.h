// Additional SDK declarations needed by Swift tests in both Xcode and SwiftPM.
// Import the original headers; their implementations remain in the SDK.
// Keep generated Swift interfaces out of this module to avoid import cycles.

// Load the owning module before categories so Swift retains the base types' module identity.
@import _SentryPrivate;
#import "../../Sentry/SentryFileIO.h"
#import "../../Sentry/SentryJSONStreamWriter.h"
#import "../../Sentry/include/NSMutableDictionary+Sentry.h"
#import "../../Sentry/include/SentryCrashStackEntryMapper.h"
#import "../../Sentry/include/SentryFormatter.h"
#import "../../Sentry/include/SentryGeo+Private.h"
#import "../../Sentry/include/SentryInternalNotificationNames.h"
#import "../../Sentry/include/SentrySampleDecision+Private.h"
#import "../../Sentry/include/SentryTracer+Private.h"
#import "../../Sentry/include/SentryTransportFactory.h"
#import "../../Sentry/include/SentryWeakMap.h"
#import "../../SentryNativeUtils/include/SentryAsyncSafeLog.h"
// File-manager tests also need these declarations without the V9 profiler wrapper's guards.
#import "SentryFileManager+Test.h"
