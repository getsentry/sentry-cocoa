#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, SentryProfilingTraceDecision) {
    SentryProfilingTraceDecisionNone,
    SentryProfilingTraceDecisionContinuous,
    SentryProfilingTraceDecisionTransaction,
};
