#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Keeps the SDK's transport off the network in tests that start it through the public API.
 *
 * These tests can't inject a test transport, so without this every envelope is posted to the
 * DSN host and closing the SDK blocks until the requests complete.
 */
@interface SentryObjCTestURLSession : NSObject

/** A shared session that answers every request with an empty HTTP 200 response. */
@property (class, nonatomic, readonly) NSURLSession *session;

@end

NS_ASSUME_NONNULL_END
