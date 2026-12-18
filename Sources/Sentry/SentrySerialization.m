#import "SentrySerialization.h"
#import "SentryDateUtils.h"
#import "SentryError.h"
#import "SentryInternalDefines.h"
#import "SentryInternalSerializable.h"
#import "SentryLogC.h"
#import "SentrySwift.h"

NS_ASSUME_NONNULL_BEGIN

@implementation SentrySerialization

+ (NSDictionary *_Nullable)deserializeDictionaryFromJsonData:(NSData *)data
{
    NSError *error = nil;
    NSDictionary *_Nullable eventDictionary = [NSJSONSerialization JSONObjectWithData:data
                                                                              options:0
                                                                                error:&error];
    if (nil != error) {
        SENTRY_LOG_ERROR(@"Failed to deserialize json item dictionary: %@", error);
    }

    return eventDictionary;
}

+ (NSArray *_Nullable)deserializeArrayFromJsonData:(NSData *)data
{
    NSError *error = nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (nil != error) {
        SENTRY_LOG_ERROR(@"Failed to deserialize json item array: %@", error);
        return nil;
    }
    if (![json isKindOfClass:[NSArray class]]) {
        SENTRY_LOG_ERROR(
            @"Deserialized json is not an NSArray, found %@", NSStringFromClass([json class]));
        return nil;
    }
    return (NSArray *)json;
}

@end

NS_ASSUME_NONNULL_END

NS_ASSUME_NONNULL_BEGIN

// Event, Exception, DebugImage, Message, Thread, User, Request, Breadcrumb, and Stacktrace
// are Swift classes. The internal serializable conformance stays in Objective-C
// so the public Swift interfaces do not expose the private protocol.
@interface SentryEvent (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryEvent (SentryInternalSerializableConformance)
@end

@interface SentryException (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryException (SentryInternalSerializableConformance)
@end

@interface SentryBreadcrumb (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryBreadcrumb (SentryInternalSerializableConformance)
@end

@interface SentryDebugImage (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryDebugImage (SentryInternalSerializableConformance)
@end

@interface SentryMessage (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryMessage (SentryInternalSerializableConformance)

// The public header never declared this override. Keeping it in Objective-C preserves
// NSDictionary's description format without adding a Swift API member.
- (NSString *)description
{
    return [NSString stringWithFormat:@"<%@: %p, %@>", [self class], self, [self serialize]];
}

@end

@interface SentryThread (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryThread (SentryInternalSerializableConformance)
@end

@interface SentryUser (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryUser (SentryInternalSerializableConformance)
@end

@interface SentryRequest (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryRequest (SentryInternalSerializableConformance)
@end

@interface SentryStacktrace (SentryInternalSerializableConformance) <SentryInternalSerializable>
@end

@implementation SentryStacktrace (SentryInternalSerializableConformance)
@end

NS_ASSUME_NONNULL_END
