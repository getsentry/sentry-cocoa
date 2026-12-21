#import "SentryBlockHelper.h"
#import <objc/runtime.h>

@implementation SentryBlockHelper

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

@end
