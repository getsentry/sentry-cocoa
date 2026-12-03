#import "NSMutableDictionary+Sentry.h"
#import <objc/runtime.h>

@implementation SentryDictionary

+ (void)mergeEntriesFromDictionary:(NSDictionary *)dictionary
                    intoDictionary:(NSMutableDictionary *)destination
{
    [dictionary enumerateKeysAndObjectsUsingBlock:^(id otherKey, id otherObj, BOOL *stop) {
        if ([otherObj isKindOfClass:NSDictionary.class] &&
            [destination[otherKey] isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *mergedDict = ((NSDictionary *)destination[otherKey]).mutableCopy;
            [SentryDictionary mergeEntriesFromDictionary:otherObj intoDictionary:mergedDict];
            destination[otherKey] = mergedDict;
            return;
        }

        destination[otherKey] = otherObj;
    }];
}

+ (void)setBoolValue:(nullable NSNumber *)value
              forKey:(NSString *)key
      intoDictionary:(NSMutableDictionary *)destination
{
    if (value != nil) {
        [destination setValue:@([value boolValue]) forKey:key];
    }
}

+ (BOOL)isBlock:(id)value
{
    static dispatch_once_t onceToken;
    static Class blockClass;
    dispatch_once(&onceToken, ^{
        blockClass = object_getClass(^ { });
        Class superclass = class_getSuperclass(blockClass);
        while (superclass != Nil && superclass != NSObject.class) {
            blockClass = superclass;
            superclass = class_getSuperclass(blockClass);
        }
    });
    return [value isKindOfClass:blockClass];
}

+ (SentryDictionaryObjectPairBlock)objectPairBlockFromValue:(id)value
{
    return [self isBlock:value] ? value : nil;
}

@end
