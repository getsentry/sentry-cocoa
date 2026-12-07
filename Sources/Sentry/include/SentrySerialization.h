#import "SentryDefines.h"
#import "SentryLevel.h"

@class SentryEnvelope;
@class SentrySession;

NS_ASSUME_NONNULL_BEGIN

@interface SentrySerialization : NSObject

/**
 * Retrieves the json object from an event envelope item data.
 */
+ (NSDictionary *_Nullable)deserializeDictionaryFromJsonData:(NSData *)data;

/**
 * Retrieves the json object from an event envelope item data.
 */
+ (NSArray *_Nullable)deserializeArrayFromJsonData:(NSData *)data;

@end

NS_ASSUME_NONNULL_END
