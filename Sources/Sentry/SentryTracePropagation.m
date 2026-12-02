#import "SentryDeprecated+Private.h"
#import <SentryBaggage.h>
#import <SentryInternalDefines.h>
#import <SentryLogC.h>
#import <SentrySwift.h>
#import <SentryTraceHeader.h>
#import <SentryTracePropagation.h>
#import <SentryURLRequestWrapper.h>

static NSString *const SENTRY_TRACEPARENT = @"traceparent";

@implementation SentryTracePropagation

+ (void)addBaggageHeader:(nullable SentryBaggage *)baggage
                traceHeader:(SentryTraceHeader *)traceHeader
       propagateTraceparent:(BOOL)propagateTraceparent
    tracePropagationTargets:(NSArray *_Nullable)tracePropagationTargets
                 forRequest:(SentryURLRequestWrapper *)requestWrapper
                     onTask:(NSURLSessionTask *)sessionTask
{
    // Use the caller's snapshot instead of reading sessionTask.currentRequest again — the
    // property is volatile and can become a zombie between repeated accesses if the task
    // completes on another thread.
    NSURLRequest *request = requestWrapper.request;

    if (![SentryTracePropagation isTargetMatch:SENTRY_UNWRAP_NULLABLE(NSURL, request.URL)
                                   withTargets:tracePropagationTargets ?: @[]]) {
        SENTRY_LOG_DEBUG(
            @"Not adding trace_id and baggage headers for %@", request.URL.absoluteString);
        return;
    }
    NSString *baggageHeader = @"";

    if (baggage != nil) {
        NSString *_Nullable rawHeader = [request valueForHTTPHeaderField:SentryBaggageHeaderField];
        NSDictionary *originalBaggage = [SentryBaggageSerialization decode:rawHeader ?: @""];
        if (originalBaggage[@"sentry-trace_id"] == nil) {
            baggageHeader = [baggage toHTTPHeaderWithOriginalBaggage:originalBaggage];
        }
    }

    // CFNetwork may read currentRequest concurrently, so never mutate it in place.
    SEL setCurrentRequestSelector = NSSelectorFromString(@"setCurrentRequest:");
    if ([sessionTask respondsToSelector:setCurrentRequestSelector]) {
        NSMutableURLRequest *newRequest = [request mutableCopy];
        [SentryTracePropagation addHeaderFieldsToRequest:newRequest
                                             traceHeader:traceHeader
                                           baggageHeader:baggageHeader
                                    propagateTraceparent:propagateTraceparent];

        void (*func)(id, SEL, id param)
            = (void *)[sessionTask methodForSelector:setCurrentRequestSelector];
        func(sessionTask, setCurrentRequestSelector, newRequest);
    }
}

+ (void)addHeaderFieldsToRequest:(NSMutableURLRequest *)request
                     traceHeader:(SentryTraceHeader *)traceHeader
                   baggageHeader:(NSString *)baggageHeader
            propagateTraceparent:(BOOL)propagateTraceparent
{
    if ([request valueForHTTPHeaderField:SentryTraceHeaderField] == nil) {
        [request setValue:traceHeader.value forHTTPHeaderField:SentryTraceHeaderField];
    }

    if (propagateTraceparent && [request valueForHTTPHeaderField:SENTRY_TRACEPARENT] == nil) {

        NSString *traceparent = [NSString stringWithFormat:@"00-%@-%@-%02x",
            traceHeader.traceId.sentryIdString, traceHeader.spanId.sentrySpanIdString,
            traceHeader.sampled == kSentrySampleDecisionYes ? 1 : 0];

        [request setValue:traceparent forHTTPHeaderField:SENTRY_TRACEPARENT];
    }

    if (baggageHeader.length > 0) {
        [request setValue:baggageHeader forHTTPHeaderField:SentryBaggageHeaderField];
    }
}

+ (BOOL)isTargetMatch:(NSURL *)URL withTargets:(NSArray *)targets
{
    for (id targetCheck in targets) {
        if ([targetCheck isKindOfClass:[NSRegularExpression class]]) {
            NSString *string = URL.absoluteString;
            NSUInteger numberOfMatches =
                [targetCheck numberOfMatchesInString:string
                                             options:0
                                               range:NSMakeRange(0, [string length])];
            if (numberOfMatches > 0) {
                return YES;
            }
        } else if ([targetCheck isKindOfClass:[NSString class]]) {
            if ([URL.absoluteString containsString:targetCheck]) {
                return YES;
            }
        }
    }

    return NO;
}

@end
