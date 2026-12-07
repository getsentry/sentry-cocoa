#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SentryProfilingFrameMeasurements : NSObject

@property (nonatomic, copy, readonly)
    NSArray<NSDictionary<NSString *, NSNumber *> *> *slowFrameTimestamps;
@property (nonatomic, copy, readonly)
    NSArray<NSDictionary<NSString *, NSNumber *> *> *frozenFrameTimestamps;
@property (nonatomic, copy, readonly)
    NSArray<NSDictionary<NSString *, NSNumber *> *> *frameRateTimestamps;

- (instancetype)initWithSlowFrameTimestamps:
                    (NSArray<NSDictionary<NSString *, NSNumber *> *> *)slowFrameTimestamps
                      frozenFrameTimestamps:
                          (NSArray<NSDictionary<NSString *, NSNumber *> *> *)frozenFrameTimestamps
                        frameRateTimestamps:
                            (NSArray<NSDictionary<NSString *, NSNumber *> *> *)frameRateTimestamps;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
