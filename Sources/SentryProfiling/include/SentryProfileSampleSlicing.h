#import "SentryProfilingSample.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

NSArray<SentryProfilingSample *> *_Nullable sentry_slicedProfileSamples(
    NSArray<SentryProfilingSample *> *samples, uint64_t startSystemTime, uint64_t endSystemTime);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
