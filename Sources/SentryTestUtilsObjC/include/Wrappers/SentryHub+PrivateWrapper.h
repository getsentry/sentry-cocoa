#import "SentryDefines.h"
@import _SentryPrivate;

NS_ASSUME_NONNULL_BEGIN

// As with the client test initializer, erase only Swift-owned types at the Clang boundary.
@interface SentryHubInternal (Test)

- (instancetype)initWithClient:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryClientInternal))client
                      andScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
      activeCrashReporterState:(SENTRY_SWIFT_MIGRATION_ID(
                                   id<SentryCrashReporterState>))activeCrashReporterState
              andDispatchQueue:(SENTRY_SWIFT_MIGRATION_ID(SentryDispatchQueueWrapper))dispatchQueue
    NS_SWIFT_NAME(init(testClient:andScope:activeCrashReporterState:andDispatchQueue:));

- (instancetype)initWithClient:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryClientInternal))client
                      andScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
      activeCrashReporterState:(SENTRY_SWIFT_MIGRATION_ID(
                                   id<SentryCrashReporterState>))activeCrashReporterState
          scopeContextEnricher:(SENTRY_SWIFT_MIGRATION_ID(
                                   id<SentryScopeContextEnricher>))scopeContextEnricher
              andDispatchQueue:(SENTRY_SWIFT_MIGRATION_ID(SentryDispatchQueueWrapper))dispatchQueue
    NS_SWIFT_NAME(init(client:andScope:activeCrashReporterState:scopeContextEnricher:andDispatchQueue:));

- (NSArray *)installedIntegrations;
- (NSSet<NSString *> *)installedIntegrationNames;

- (BOOL)eventContainsOnlyHandledErrors:(NSDictionary *)eventDictionary;
@end

// Xcode imports the typed SDK property directly; redeclaring it creates ambiguous accessors.
#if SWIFT_PACKAGE
@interface SentryHubInternal (TestAccess)
- (nullable SENTRY_SWIFT_MIGRATION_ID(SentrySession))session NS_SWIFT_NAME(test_session());
- (void)setSession:(nullable SENTRY_SWIFT_MIGRATION_ID(SentrySession))session
    NS_SWIFT_NAME(test_setSession(_:));
@end
#endif

NS_ASSUME_NONNULL_END
