#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef id _Nullable (^SentryDictionaryObjectPairBlock)(id first, id second);

@interface SentryDictionary : NSObject

/**
 * Merges the otherDictionary into the given dictionary by overriding existing keys with the values
 * of the other dictionary.
 */
+ (void)mergeEntriesFromDictionary:(NSDictionary *)dictionary
                    intoDictionary:(NSMutableDictionary *)destination;

+ (void)setBoolValue:(nullable NSNumber *)value
              forKey:(NSString *)key
      intoDictionary:(NSMutableDictionary *)destination;

+ (BOOL)isBlock:(nullable id)value NS_SWIFT_NAME(isBlock(_:));

/** Returns a native block. The caller must know that the block takes and returns objects. */
+ (nullable SentryDictionaryObjectPairBlock)objectPairBlockFromValue:(nullable id)value
    NS_SWIFT_NAME(objectPairBlock(from:));

@end

NS_ASSUME_NONNULL_END
