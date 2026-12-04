#import "SentryProfilerMutableState.h"

@implementation SentryProfilerMutableState {
    NSMutableDictionary<NSString *, NSNumber *> *_frameIndexLookup;
}

- (instancetype)init
{
    if (self = [super init]) {
        _samples = [NSMutableArray<SentryProfilingSample *> array];
        _stacks = [NSMutableArray<NSArray<NSNumber *> *> array];
        _frames = [NSMutableArray<NSDictionary<NSString *, id> *> array];
        _threadMetadata = [NSMutableDictionary<NSString *, NSMutableDictionary *> dictionary];
        _frameIndexLookup = [NSMutableDictionary<NSString *, NSNumber *> dictionary];
        _stackIndexLookup = [NSMutableDictionary<NSString *, NSNumber *> dictionary];
    }
    return self;
}

- (NSNumber *)frameIndexForInstructionAddress:(NSString *)instructionAddress
                          resolveFunctionName:
                              (NSString * (^NS_NOESCAPE _Nullable)(void))resolveFunctionName
{
    NSNumber *frameIndex = _frameIndexLookup[instructionAddress];
    if (frameIndex != nil) {
        return frameIndex;
    }

    NSMutableDictionary<NSString *, id> *frame = [NSMutableDictionary dictionary];
    frame[@"instruction_addr"] = instructionAddress;
    if (resolveFunctionName != nil) {
        frame[@"function"] = resolveFunctionName();
    }
    NSNumber *newFrameIndex = @(_frames.count);
    _frameIndexLookup[instructionAddress] = newFrameIndex;
    [_frames addObject:frame];
    return newFrameIndex;
}

- (NSDictionary<NSString *, id> *)copyProfilingData
{
    NSMutableArray<SentryProfilingSample *> *const samples = [_samples copy];
    NSMutableArray<NSArray<NSNumber *> *> *const stacks = [_stacks copy];
    NSMutableArray<NSDictionary<NSString *, id> *> *const frames = [_frames copy];

    // thread metadata contains a mutable substructure, so it's not enough to perform a copy of
    // the top-level dictionary, we need to go deeper to copy the mutable subdictionaries
    NSMutableDictionary<NSString *, NSDictionary *> *const threadMetadata =
        [NSMutableDictionary<NSString *, NSDictionary *> dictionary];
    [_threadMetadata enumerateKeysAndObjectsUsingBlock:^(NSString *_Nonnull key,
        NSDictionary *_Nonnull obj, BOOL *_Nonnull stop) { threadMetadata[key] = [obj copy]; }];

    return @{
        @"profile" : @ {
            @"samples" : samples,
            @"stacks" : stacks,
            @"frames" : frames,
            @"thread_metadata" : threadMetadata,
        }
    };
}

@end
