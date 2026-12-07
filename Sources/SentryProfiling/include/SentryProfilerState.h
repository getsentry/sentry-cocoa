#import "SentryProfilerMutableState.h"
#import <Foundation/Foundation.h>

/*
 * This file should not contain any C++ interfaces so it can be used from Swift tests. See
 * SentryProfilerState+Backtrace.h.
 */

NS_ASSUME_NONNULL_BEGIN

/**
 * Parses a symbol that is returned from @c backtrace_symbols()  which encodes information
 * like the frame index, image name, function name, and offset in a single string.
 * @discussion For the input:
 *  @code
 * 2 UIKitCore 0x00000001850d97ac -[UIFieldEditor _fullContentInsetsFromFonts] + 160
 * @endcode
 * This function would return:
 * @code -[UIFieldEditor _fullContentInsetsFromFonts] @endcode
 * @note If the format does not match the expected format, this returns the input string.
 */
NSString *parseBacktraceSymbolsFunctionName(const char *symbol);

@interface SentryProfilerState : NSObject
/** Cache the current thread ID. Call from the main thread. */
- (void)cacheMainThreadID;
// All functions are safe to call from multiple threads concurrently
- (void)mutate:(void (^)(SentryProfilerMutableState *))block;
- (NSDictionary<NSString *, id> *)copyProfilingData;
/** Samples appended after the snapshot must remain available for the next chunk. */
- (NSDictionary<NSString *, id> *)copyAndClearProfilingData;
- (void)clear;
@end

NS_ASSUME_NONNULL_END
