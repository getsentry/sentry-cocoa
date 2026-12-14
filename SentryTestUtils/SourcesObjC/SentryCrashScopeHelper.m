#import "SentryCrashScopeHelper.h"

#import "SentryCrashScopeObserver.h"

@implementation SentryCrashScopeHelper

+ (NSObject *)getScopeObserverWithMaxBreacdrumb:(NSInteger)maxBreadcrumbs
{
    return [[SentryCrashScopeObserver alloc] initWithMaxBreadcrumbs:maxBreadcrumbs];
}

@end
