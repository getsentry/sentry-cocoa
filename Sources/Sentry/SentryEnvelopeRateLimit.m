#import "SentryEnvelopeRateLimit.h"
#import "SentrySwift.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryEnvelopeRateLimit ()

@property (nonatomic, strong) id<SentryRateLimits> rateLimits;
@property (nonatomic, weak) id<SentryEnvelopeRateLimitDelegate> delegate;

@end

@implementation SentryEnvelopeRateLimit

- (instancetype)initWithRateLimits:(id<SentryRateLimits>)sentryRateLimits
{
    if (self = [super init]) {
        self.rateLimits = sentryRateLimits;
    }
    return self;
}

- (void)setDelegate:(id<SentryEnvelopeRateLimitDelegate>)delegate
{
    _delegate = delegate;
}

- (SentryEnvelope *)removeRateLimitedItems:(SentryEnvelope *)envelope
{
    if (nil == envelope) {
        return envelope;
    }

    SentryEnvelope *result = envelope;

    NSArray<SentryEnvelopeItem *> *itemsToDrop = [self getEnvelopeItemsToDrop:envelope.items];

    if (itemsToDrop.count > 0) {
        NSArray<SentryEnvelopeItem *> *itemsToSend = [self getItemsToSend:envelope.items
                                                          withItemsToDrop:itemsToDrop];

        result = [[SentryEnvelope alloc] initWithHeader:envelope.header items:itemsToSend];
    }

    return result;
}

- (NSArray<SentryEnvelopeItem *> *)getEnvelopeItemsToDrop:(NSArray<SentryEnvelopeItem *> *)items
{
    NSMutableArray<SentryEnvelopeItem *> *itemsToDrop = [[NSMutableArray alloc] init];

    for (SentryEnvelopeItem *item in items) {
        SentryDataCategory rateLimitCategory =
            [SentryDataCategoryMapper categoryForEnvelopeItemType:item.type];
        if ([self isRateLimitActiveForCategory:rateLimitCategory]) {
            [itemsToDrop addObject:item];
            [self.delegate envelopeItemDropped:item withCategory:rateLimitCategory];
        }
    }

    return itemsToDrop;
}

- (BOOL)isRateLimitActiveForCategory:(SentryDataCategory)category
{
    if ([self.rateLimits isRateLimitActive:category]) {
        return YES;
    }

    // Logs and metrics have a count and a size category. While the size category is rate limited,
    // Relay rejects all logs or metrics, and its response can name only the size category. So a
    // size limit must drop the items as well, see
    // https://develop.sentry.dev/sdk/telemetry/logs/#data-category-and-rate-limiting and
    // https://develop.sentry.dev/sdk/telemetry/metrics/#data-category-and-rate-limiting
    switch (category) {
    case SentryDataCategoryLogItem:
        return [self.rateLimits isRateLimitActive:SentryDataCategoryLogByte];
    case SentryDataCategoryTraceMetric:
        return [self.rateLimits isRateLimitActive:SentryDataCategoryTraceMetricByte];
    default:
        return NO;
    }
}

- (NSArray<SentryEnvelopeItem *> *)getItemsToSend:(NSArray<SentryEnvelopeItem *> *)allItems
                                  withItemsToDrop:
                                      (NSArray<SentryEnvelopeItem *> *_Nonnull)itemsToDrop
{
    NSMutableArray<SentryEnvelopeItem *> *itemsToSend = [[NSMutableArray alloc] init];

    for (SentryEnvelopeItem *item in allItems) {
        if (![itemsToDrop containsObject:item]) {
            [itemsToSend addObject:item];
        }
    }

    return itemsToSend;
}

@end

NS_ASSUME_NONNULL_END
