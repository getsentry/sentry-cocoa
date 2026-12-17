#import "SentryDefines.h"

NS_ASSUME_NONNULL_BEGIN

// The block returns `id` so this Swift-visible header does not name the Swift class.
typedef SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace) _Nullable (^SentryFileIOStacktraceRetrieval)(
    void);

@interface SentryFileIOTrackerHelper : NSObject
SENTRY_NO_INIT

- (instancetype)initWithThreadInspector:(SentryFileIOStacktraceRetrieval)stacktraceRetrieval;

- (void)enable;

- (void)disable;

/**
 * Measure NSData 'writeToFile:atomicall:' method.
 */
- (BOOL)measureNSData:(NSData *)data
             writeToFile:(NSString *)path
              atomically:(BOOL)useAuxiliaryFile
                  origin:(NSString *)origin
    processDirectoryPath:(NSString *)processDirectoryPath
                  method:(BOOL (^)(NSString *, BOOL))method;

/**
 * Measure NSData 'writeToFile:options:error:' method.
 */
- (BOOL)measureNSData:(NSData *)data
             writeToFile:(NSString *)path
                 options:(NSDataWritingOptions)writeOptionsMask
                  origin:(NSString *)origin
    processDirectoryPath:(NSString *)processDirectoryPath
                   error:(NSError **)error
                  method:(BOOL (^)(NSString *, NSDataWritingOptions, NSError **))method;

/**
 * Measure NSData 'initWithContentsOfFile:options:' method.
 */
- (void)measureNSDataFromFile:(NSString *)path
                       origin:(NSString *)origin
         processDirectoryPath:(NSString *)processDirectoryPath
                       method:(NSNumber *_Nullable (^)(void))method;

/**
 * Measure NSData 'initWithContentsOfURL:options:error:' method.
 */
- (void)measureNSDataFromURL:(NSURL *)url
                      origin:(NSString *)origin
        processDirectoryPath:(NSString *)processDirectoryPath
                      method:(NSNumber * (^)(void))method;

/**
 * Measure NSFileManager 'createFileAtPath:contents:attributes::' method.
 */
- (BOOL)measureNSFileManagerCreateFileAtPath:(NSString *)path
                                        data:(NSData *)data
                                  attributes:(NSDictionary<NSFileAttributeKey, id> *)attributes
                                      origin:(NSString *)origin
                        processDirectoryPath:(NSString *)processDirectoryPath
                                      method:(BOOL (^)(NSString *, NSData *,
                                                 NSDictionary<NSFileAttributeKey, id> *))method;

// MARK: - Internal Methods available for Swift Extension

- (nullable SENTRY_SWIFT_MIGRATION_ID(SentrySpan))spanForPath:(NSString *)path
                                                       origin:(NSString *)origin
                                                    operation:(NSString *)operation
                                         processDirectoryPath:(NSString *)processDirectoryPath;

- (nullable SENTRY_SWIFT_MIGRATION_ID(SentrySpan))spanForPath:(NSString *)path
                                                       origin:(NSString *)origin
                                                    operation:(NSString *)operation
                                         processDirectoryPath:(NSString *)processDirectoryPath
                                                         size:(NSUInteger)size;

@end

NS_ASSUME_NONNULL_END
