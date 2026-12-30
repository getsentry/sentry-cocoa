#import "SentryCrashReportConverter.h"
#import "SentryDateUtils.h"
#import "SentryFormatter.h"
#import "SentryInternalDefines.h"
#import "SentryLogC.h"
#import "SentrySanitizerUtils.h"
#import "SentrySwift.h"
#import <signal.h>
#import <stdint.h>

static NSString *const SentryCrashReportConverterErrorDomain
    = @"io.sentry.SentryCrashReportConverter";
// Sentry SDKs before May 2023 could persist this sentinel between chained async stacks.
static const uintptr_t SentryLegacyAsyncStackTraceMarker = UINTPTR_MAX - 1234;
// Relay currently truncates exception values to 8192 characters and discards events
// over 1MiB. 512 gives us enough characters to identify without too much bloat.
const NSUInteger SentryMaxCrashExceptionValueLength = 512;

@interface SentryCrashReportConverter ()

@property (nonatomic, strong) NSDictionary *report;
@property (nonatomic, assign) NSInteger crashedThreadIndex;
@property (nonatomic, strong) NSDictionary *exceptionContext;
@property (nonatomic, copy) NSArray<NSDictionary *> *exceptionFrames;
@property (nonatomic, strong) NSArray *binaryImages;
@property (nonatomic, strong) NSArray *threads;
@property (nonatomic, strong) NSDictionary *systemContext;
@property (nonatomic, strong) NSDictionary *applicationStats;
@property (nonatomic, strong) NSString *diagnosis;
@property (nonatomic, strong) SentryInAppLogic *inAppLogic;

@end

@implementation SentryCrashReportConverter

- (instancetype)initWithReport:(NSDictionary *)report inAppLogic:(SentryInAppLogic *)inAppLogic
{
    self = [super init];
    if (self) {
        self.report = report;
        self.inAppLogic = inAppLogic;

        NSDictionary *userContextUnMerged = report[@"user"];
        if (userContextUnMerged == nil) {
            userContextUnMerged = @{ };
        }

        // Preserve compatibility with stored reports that put scope fields directly in userInfo
        // or in a root-level sentry_sdk_scope. KSCrash writes sentry_sdk_scope inside the
        // already-open user object. Merge both locations, retaining root-level precedence.
        NSMutableDictionary *userContextMerged =
            [[NSMutableDictionary alloc] initWithDictionary:userContextUnMerged];
        NSDictionary *nestedScope = userContextUnMerged[@"sentry_sdk_scope"];
        if ([nestedScope isKindOfClass:NSDictionary.class]) {
            [userContextMerged addEntriesFromDictionary:nestedScope];
        }
        [userContextMerged addEntriesFromDictionary:report[@"sentry_sdk_scope"] ?: @{ }];
        [userContextMerged removeObjectForKey:@"sentry_sdk_scope"];
        self.userContext = userContextMerged;

        NSDictionary *crashContext;
        id recrashReport = report[@"recrash_report"];
        NSDictionary *recrashDict =
            [recrashReport isKindOfClass:[NSDictionary class]] ? recrashReport : nil;

        if (nil != recrashDict[@"crash"]) {
            crashContext = recrashDict[@"crash"];
        } else {
            crashContext = report[@"crash"];
        }

        if (nil != recrashDict[@"binary_images"]) {
            self.binaryImages = recrashDict[@"binary_images"];
        } else {
            self.binaryImages = report[@"binary_images"];
        }

        self.diagnosis = crashContext[@"diagnosis"];
        self.exceptionContext = crashContext[@"error"];
        if ([self isLastExceptionBacktraceReliableForUserContext:userContextUnMerged]) {
            id saved = crashContext[@"last_exception_backtrace"];
            if ([saved isKindOfClass:NSDictionary.class] &&
                [saved[@"contents"] isKindOfClass:NSArray.class]) {
                self.exceptionFrames = saved[@"contents"];
            }
        }
        [self initThreads:crashContext[@"threads"]];

        self.systemContext = report[@"system"];
        if (self.systemContext[@"application_stats"] != nil) {
            self.applicationStats = self.systemContext[@"application_stats"];
        }
    }
    return self;
}

- (BOOL)isLastExceptionBacktraceReliableForUserContext:(NSDictionary *)userContext
{
    if (![self.exceptionContext isKindOfClass:NSDictionary.class]) {
        return NO;
    }
    id type = self.exceptionContext[@"type"];
    // KSCrash fills this from the callStackReturnAddresses of the exception it reports. The crashed
    // thread only has the stack of the exception handler.
    if ([type isEqual:@"nsexception"]) {
        return YES;
    }
    // Trust the writing process, not the options or recorder in use during readback. Older
    // reports can have last_exception_backtrace from an unrelated, already-caught C++ throw.
    return [type isEqual:@"cpp_exception"] && [userContext[@"sentry_cpp_throw_stack"] isEqual:@YES];
}

- (void)initThreads:(NSArray<NSDictionary *> *)threads
{
    if (nil != threads && [threads isKindOfClass:[NSArray class]]) {
        // SentryCrash sometimes produces recrash_reports where an element of threads is a
        // NSString instead of a NSDictionary. When this happens we can't read the details of
        // the thread, but we have to discard it. Otherwise we would crash.
        NSPredicate *onlyNSDictionary = [NSPredicate predicateWithBlock:^BOOL(id object,
            NSDictionary *bindings) { return [object isKindOfClass:[NSDictionary class]]; }];
        self.threads = [threads filteredArrayUsingPredicate:onlyNSDictionary];

        for (NSUInteger i = 0; i < self.threads.count; i++) {
            NSDictionary *thread = self.threads[i];
            if ([thread[@"crashed"] boolValue]) {
                self.crashedThreadIndex = (NSInteger)i;
                break;
            }
        }
    }
}

- (SentryEvent *_Nullable)convertReportToEvent
{
    @try {
        SentryEvent *event = [[SentryEvent alloc] initWithLevel:kSentryLevelFatal];
        if ([self.report[@"report"][@"timestamp"] isKindOfClass:NSNumber.class]) {
            event.timestamp = [NSDate
                dateWithTimeIntervalSince1970:[self.report[@"report"][@"timestamp"] integerValue]];
        } else if ([self.report[@"report"][@"timestamp"] isKindOfClass:NSString.class]) {
            event.timestamp = sentry_fromIso8601String(
                SENTRY_UNWRAP_NULLABLE(NSString, self.report[@"report"][@"timestamp"]));
        }
        event.threads = [self convertThreads];
        event.exceptions = [self convertExceptions];
        event.debugMeta = [self debugMetaForThreads:event.threads exceptions:event.exceptions];

        event.dist = self.userContext[@"dist"];
        event.environment = self.userContext[@"environment"];

        NSMutableDictionary *mutableContext =
            [[NSMutableDictionary alloc] initWithDictionary:self.userContext[@"context"] ?: @{ }];
        if (self.userContext[@"traceContext"]) {
            mutableContext[@"trace"] = self.userContext[@"traceContext"];
        }

        NSMutableDictionary *appContext;
        if (mutableContext[@"app"] != nil) {
            appContext = [mutableContext[@"app"] mutableCopy];
        } else {
            appContext = [[NSMutableDictionary alloc] init];
        }
        appContext[@"in_foreground"] = self.applicationStats[@"application_in_foreground"];
        appContext[@"is_active"] = self.applicationStats[@"application_active"];
        mutableContext[@"app"] = appContext;
        [self addNSExceptionUserInfoToContext:mutableContext];
        event.context = mutableContext;

        event.extra = self.userContext[@"extra"];
        event.tags = self.userContext[@"tags"];
        //    event.level we do not set the level here since this always resulted
        //    from a fatal crash

        event.user = [self convertUser];
        event.breadcrumbs = [self convertBreadcrumbs];

        // The releaseName must be set on the userInfo of SentryCrash.sharedInstance
        event.releaseName = self.userContext[@"release"];

        // We want to set the release and dist to the version from the crash report
        // itself otherwise it can happen that we have two different versions when
        // the app crashes right before an app update #218 #219
        if (nil == event.releaseName && appContext[@"app_identifier"] && appContext[@"app_version"]
            && appContext[@"app_build"]) {
            event.releaseName =
                [NSString stringWithFormat:@"%@@%@+%@", appContext[@"app_identifier"],
                    appContext[@"app_version"], appContext[@"app_build"]];
        }

        if (nil == event.dist && appContext[@"app_build"]) {
            event.dist = appContext[@"app_build"];
        }

        return event;
    } @catch (NSException *exception) {
        SENTRY_LOG_ERROR(@"Could not convert report:%@", exception.description);
    }
    return nil;
}

- (SentryUser *_Nullable)convertUser
{
    SentryUser *user = nil;
    if (nil != self.userContext[@"user"]) {
        NSDictionary *storedUser = self.userContext[@"user"];
        user = [[SentryUser alloc] init];
        user.userId = storedUser[@"id"];
        user.email = storedUser[@"email"];
        user.username = storedUser[@"username"];
        user.data = storedUser[@"data"];
    }
    return user;
}

- (NSMutableArray<SentryBreadcrumb *> *)convertBreadcrumbs
{
    NSMutableArray *breadcrumbs = [[NSMutableArray alloc] init];
    if (nil != self.userContext[@"breadcrumbs"]) {
        NSArray *storedBreadcrumbs = self.userContext[@"breadcrumbs"];
        for (NSDictionary *storedCrumb in storedBreadcrumbs) {
            SentryLevel level = [self sentryLevelFromString:storedCrumb[@"level"]];
            NSString *category
                = storedCrumb[@"category"] ?: @"default"; // The default value is the same as the
                                                          // one in SentryBreadcrumb.init
            NSDictionary *data = storedCrumb[@"data"];
            SentryBreadcrumb *crumb = data
                ? [[SentryBreadcrumb alloc] initWithLevel:level category:category data:data]
                : [[SentryBreadcrumb alloc] initWithLevel:level category:category];
            crumb.message = storedCrumb[@"message"];
            crumb.type = storedCrumb[@"type"];
            crumb.origin = storedCrumb[@"origin"];
            if ([storedCrumb[@"timestamp"] isKindOfClass:NSString.class]) {
                crumb.timestamp = sentry_fromIso8601String(
                    SENTRY_UNWRAP_NULLABLE(NSString, storedCrumb[@"timestamp"]));
            }
            [breadcrumbs addObject:crumb];
        }
    }
    return breadcrumbs;
}

- (SentryLevel)sentryLevelFromString:(NSString *)level
{
    if ([level isEqualToString:@"fatal"]) {
        return kSentryLevelFatal;
    } else if ([level isEqualToString:@"warning"]) {
        return kSentryLevelWarning;
    } else if ([level isEqualToString:@"info"] || [level isEqualToString:@"log"]) {
        return kSentryLevelInfo;
    } else if ([level isEqualToString:@"debug"]) {
        return kSentryLevelDebug;
    } else if ([level isEqualToString:@"error"]) {
        return kSentryLevelError;
    }
    return kSentryLevelError;
}

- (NSDictionary *)registersForThreadIndex:(NSInteger)threadIndex
{
    NSDictionary *thread = self.threads[threadIndex];
    NSMutableDictionary *registers = [[NSMutableDictionary alloc] init];
    for (NSString *key in [thread[@"registers"][@"basic"] allKeys]) {
        [registers setValue:sentry_formatHexAddress(thread[@"registers"][@"basic"][key])
                     forKey:key];
    }
    return registers;
}

- (NSDictionary *)binaryImageForAddress:(uintptr_t)address
{
    NSDictionary *result = nil;
    for (NSDictionary *binaryImage in self.binaryImages) {
        uintptr_t imageStart = (uintptr_t)[binaryImage[@"image_addr"] unsignedLongLongValue];
        uintptr_t imageEnd
            = imageStart + (uintptr_t)[binaryImage[@"image_size"] unsignedLongLongValue];
        if (address >= imageStart && address < imageEnd) {
            result = binaryImage;
            break;
        }
    }
    return result;
}

/**
 * Creates a SentryThread from crash report thread data at the specified index.
 *
 * This method includes defensive null handling to prevent crashes when processing
 * malformed crash reports. The original bug was that invalid thread index types
 * could cause crashes when accessing threadId.intValue for isMain calculation.
 */
- (SentryThread *_Nullable)threadAtIndex:(NSInteger)threadIndex
{
    if (threadIndex >= [self.threads count]) {
        return nil;
    }
    NSDictionary *threadDictionary = self.threads[threadIndex];

    // Thread index validation: We must support nil/missing indexes for backward compatibility
    // with recrash reports (see testRecrashReport_WithThreadIsStringInsteadOfDict), but we
    // must reject invalid types when present to prevent crashes from calling .intValue on
    // non-NSNumber objects. This fixes a bug where malformed crash reports could cause
    // crashes in the converter itself when accessing threadId.intValue for isMain calculation.
    id threadIndexObj = threadDictionary[@"index"];
    if (threadIndexObj != nil && ![threadIndexObj isKindOfClass:[NSNumber class]]) {
        SENTRY_LOG_ERROR(@"Thread index is not a number: %@", threadIndexObj);
        return nil;
    }
    SentryThread *thread =
        [[SentryThread alloc] initWithThreadId:SENTRY_UNWRAP_NULLABLE(NSNumber, threadIndexObj)];
    thread.stacktrace = [self stackTraceForThreadIndex:threadIndex];
    if (thread.stacktrace.frames.count == 0) {
        // If we don't have any frames, we discard the whole frame
        thread.stacktrace = nil;
    }
    thread.crashed = threadDictionary[@"crashed"];
    thread.current = threadDictionary[@"current_thread"];
    thread.name = threadDictionary[@"name"];
    // We don't have access to the MachineContextWrapper but we know first thread is always the main
    // Use null-safe check: threadIndexObj can be nil for recrash reports, and calling intValue on
    // a nil NSNumber would return 0, incorrectly marking threads without indexes as main threads.
    thread.isMain =
        [NSNumber numberWithBool:threadIndexObj != nil && [threadIndexObj intValue] == 0];
    if (nil == thread.name) {
        thread.name = threadDictionary[@"dispatch_queue"];
    }
    return thread;
}

- (SentryFrame *)convertFrame:(NSDictionary *)frameDictionary
{
    uintptr_t instructionAddress
        = (uintptr_t)[frameDictionary[@"instruction_addr"] unsignedLongLongValue];
    NSDictionary *binaryImage = [self binaryImageForAddress:instructionAddress];
    SentryFrame *frame = [[SentryFrame alloc] init];
    frame.instructionAddress = sentry_formatHexAddress(frameDictionary[@"instruction_addr"]);
    frame.imageAddress = sentry_formatHexAddress(binaryImage[@"image_addr"]);
    frame.package = binaryImage[@"name"];
    BOOL isInApp = [self.inAppLogic isInApp:binaryImage[@"name"]];
    frame.inApp = @(isInApp);
    return frame;
}

- (NSArray<SentryFrame *> *)convertFrames:(NSArray<NSDictionary *> *)rawFrames
{
    NSUInteger frameCount = rawFrames.count;
    if (frameCount <= 0) {
        return @[];
    }

    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:frameCount];
    SentryFrame *lastFrame = nil;

    for (NSDictionary *frameDictionary in rawFrames) {
        uintptr_t instructionAddress
            = (uintptr_t)[frameDictionary[@"instruction_addr"] unsignedLongLongValue];
        if (instructionAddress == SentryLegacyAsyncStackTraceMarker) {
            if (lastFrame != nil) {
                lastFrame.stackStart = @(YES);
            }
            // skip the marker frame
            continue;
        }
        lastFrame = [self convertFrame:frameDictionary];
        [frames addObject:lastFrame];
    }

    return [[frames reverseObjectEnumerator] allObjects];
}

- (SentryStacktrace *)stackTraceForThreadIndex:(NSInteger)threadIndex
{
    NSArray<SentryFrame *> *frames =
        [self convertFrames:self.threads[threadIndex][@"backtrace"][@"contents"]];
    SentryStacktrace *stacktrace =
        [[SentryStacktrace alloc] initWithFrames:frames
                                       registers:[self registersForThreadIndex:threadIndex]];
    [stacktrace fixDuplicateFrames];
    return stacktrace;
}

- (SentryStacktrace *_Nullable)lastExceptionStacktrace
{
    if (self.exceptionFrames.count == 0) {
        return nil;
    }
    for (id frame in self.exceptionFrames) {
        if (![frame isKindOfClass:NSDictionary.class]
            || ![frame[@"instruction_addr"] isKindOfClass:NSNumber.class] ||
            [frame[@"instruction_addr"] unsignedLongLongValue] == 0) {
            return nil;
        }
    }
    NSArray<SentryFrame *> *frames = [self convertFrames:self.exceptionFrames];
    // The registers in the report describe the crashed thread, not where the exception was thrown.
    return frames.count > 0 ? [[SentryStacktrace alloc] initWithFrames:frames registers:@{ }] : nil;
}

- (SentryThread *_Nullable)crashedThread
{
    return [self threadAtIndex:self.crashedThreadIndex];
}

- (SentryDebugImage *)debugMetaFromBinaryImageDictionary:(NSDictionary *)sourceImage
{
    SentryDebugImage *debugMeta = [[SentryDebugImage alloc] init];
    debugMeta.debugID = sourceImage[@"uuid"];
    debugMeta.type = SentryDebugImageType;
    // We default to 0 on the server if not sent
    if ([sourceImage[@"image_vmaddr"] integerValue] > 0) {
        debugMeta.imageVmAddress = sentry_formatHexAddress(sourceImage[@"image_vmaddr"]);
    }
    debugMeta.imageAddress = sentry_formatHexAddress(sourceImage[@"image_addr"]);
    debugMeta.imageSize = sourceImage[@"image_size"];
    debugMeta.codeFile = sourceImage[@"name"];
    return debugMeta;
}

- (void)addImageAddressesFromStacktrace:(SentryStacktrace *)stacktrace
                                  toSet:(NSMutableSet<NSString *> *)addresses
{
    for (SentryFrame *frame in stacktrace.frames) {
        NSString *address = frame.imageAddress;
        if (address != nil) {
            [addresses addObject:address];
        }
    }
}

- (NSArray<SentryDebugImage *> *)debugMetaForThreads:(NSArray<SentryThread *> *)threads
                                          exceptions:(NSArray<SentryException *> *)exceptions
{
    NSMutableSet<NSString *> *imageNames = [[NSMutableSet alloc] init];
    for (SentryThread *thread in threads) {
        [self addImageAddressesFromStacktrace:thread.stacktrace toSet:imageNames];
    }
    // A module can be present only on the original throw stack after the exception unwinds.
    for (SentryException *exception in exceptions) {
        [self addImageAddressesFromStacktrace:exception.stacktrace toSet:imageNames];
    }

    NSMutableArray<SentryDebugImage *> *result = [[NSMutableArray alloc] init];

    for (NSDictionary *sourceImage in self.binaryImages) {
        if ([imageNames containsObject:sentry_formatHexAddress(sourceImage[@"image_addr"])]) {
            [result addObject:[self debugMetaFromBinaryImageDictionary:sourceImage]];
        }
    }

    return result;
}

- (NSArray<SentryException *> *_Nullable)convertExceptions
{
    if (nil == self.exceptionContext) {
        return nil;
    }
    NSString *const exceptionType = self.exceptionContext[@"type"] ?: @"Unknown Exception";
    id rawSignal = self.exceptionContext[@"signal"];
    NSDictionary *signalContext = [rawSignal isKindOfClass:NSDictionary.class] ? rawSignal : nil;
    SentryException *exception = nil;
    if ([exceptionType isEqualToString:@"nsexception"]) {
        exception = [self parseNSException];
    } else if ([exceptionType isEqualToString:@"cpp_exception"]) {

        NSString *cppExceptionName = self.exceptionContext[@"cpp_exception"][@"name"];
        NSString *cppExceptionReason = self.exceptionContext[@"reason"];

        NSString *exceptionValue =
            [NSString stringWithFormat:@"%@: %@", cppExceptionName, cppExceptionReason];

        exception = [[SentryException alloc] initWithValue:exceptionValue type:@"C++ Exception"];

    } else if ([exceptionType isEqualToString:@"mach"]) {
        exception = [[SentryException alloc]
            initWithValue:[NSString stringWithFormat:@"Exception %@, Code %@, Subcode %@",
                              self.exceptionContext[@"mach"][@"exception"],
                              self.exceptionContext[@"mach"][@"code"],
                              self.exceptionContext[@"mach"][@"subcode"]]
                     type:self.exceptionContext[@"mach"][@"exception_name"]
                ?: @"Mach Exception"]; // The fallback value is best-attempt in case the exception
                                       // name is not available
    } else if ([exceptionType isEqualToString:@"signal"]) {
        exception = [[SentryException alloc]
            initWithValue:[NSString stringWithFormat:@"Signal %@, Code %@",
                              signalContext[@"signal"], signalContext[@"code"]]
                     type:signalContext[@"name"]
                ?: @"Signal Exception"]; // The fallback value is best-attempt in case the
                                         // exception name is not available
    } else if ([exceptionType isEqualToString:@"user"]) {
        NSString *exceptionReason =
            [NSString stringWithFormat:@"%@", self.exceptionContext[@"reason"]];
        exception =
            [[SentryException alloc] initWithValue:exceptionReason
                                              type:self.exceptionContext[@"user_reported"][@"name"]
                    ?: @"User Reported Exception"]; // The fallback value is best-attempt in case
                                                    // the exception name is not available

        NSRange match = [exceptionReason rangeOfString:@":"];
        if (match.location != NSNotFound) {
            exception = [[SentryException alloc]
                initWithValue:[[exceptionReason
                                  substringWithRange:NSMakeRange(match.location + match.length,
                                                         (exceptionReason.length - match.location)
                                                             - match.length)]
                                  stringByTrimmingCharactersInSet:[NSCharacterSet
                                                                      whitespaceCharacterSet]]
                         type:[exceptionReason substringWithRange:NSMakeRange(0, match.location)]];
        }
    } else {
        exception = [[SentryException alloc] initWithValue:@"Unknown Exception" type:exceptionType];
    }

    [self enhanceValueFromNotableAddresses:exception];

    NSArray<NSString *> *crashInfoMessages = [self crashInfoMessagesFromBinaryImages];

    // Only use image messages as the primary value for Mach and signal reports. Language
    // exceptions and user reports have their own reasons. A runtime message may be stale.
    NSSet<NSString *> *crashInfoMessageExceptionTypes =
        [NSSet setWithObjects:@"mach", @"signal", nil];
    if ([crashInfoMessageExceptionTypes containsObject:exceptionType]) {
        NSString *message = crashInfoMessages.firstObject;
        if ([signalContext[@"signal"] isEqual:@(SIGABRT)]) {
            // A recognized libc assertion takes precedence on SIGABRT.
            // Without one, keep the existing Swift message or exception value.
            message = [self libcAssertionMessage] ?: message;
        }
        if (message != nil) {
            exception.value = message;
        }
    }

    exception.mechanism = [self extractMechanismOfType:exceptionType signalContext:signalContext];

    // Attach crash_info to mechanism.data so it remains available for debugging even when we
    // don't use it as the primary value. See
    // https://develop.sentry.dev/sdk/foundations/transport/event-payloads/exception/#data
    NSSet<NSString *> *authoritativeExceptionTypes =
        [NSSet setWithObjects:@"nsexception", @"cpp_exception", @"user", nil];
    if ([authoritativeExceptionTypes containsObject:exceptionType] && exception.mechanism != nil
        && crashInfoMessages.count > 0) {
        NSMutableDictionary *data =
            [exception.mechanism.data mutableCopy] ?: [[NSMutableDictionary alloc] init];
        data[@"crash_info_messages"] = crashInfoMessages;
        exception.mechanism.data = data;
    }

    SentryThread *crashedThread = [self crashedThread];
    exception.threadId = crashedThread.threadId;
    exception.stacktrace = [self lastExceptionStacktrace] ?: crashedThread.stacktrace;

    NSString *exceptionValue = exception.value;
    if (nil != self.diagnosis && self.diagnosis.length > 0 && exceptionValue != nil
        && ![self.diagnosis containsString:exceptionValue]) {
        exceptionValue = [exceptionValue
            stringByAppendingString:[NSString stringWithFormat:@" >\n%@", self.diagnosis]];
    }
    exception.value = [self truncatedExceptionValue:exceptionValue];
    return @[ exception ];
}

- (NSString *)truncatedExceptionValue:(NSString *)value
{
    if (value == nil || value.length <= SentryMaxCrashExceptionValueLength) {
        return value;
    }

    NSRange range =
        [value rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,
                                                             SentryMaxCrashExceptionValueLength)];
    return [value substringWithRange:range];
}

- (void)addNSExceptionUserInfoToContext:(NSMutableDictionary *)context
{
    if (![self.exceptionContext[@"type"] isEqualToString:@"nsexception"]) {
        return;
    }

    NSDictionary *userInfo = [self
        contextUserInfoFromNSExceptionUserInfo:self.exceptionContext[@"nsexception"][@"userInfo"]];
    if (userInfo.count == 0) {
        return;
    }

    NSMutableDictionary *userInfoContext;
    if ([context[@"user info"] isKindOfClass:NSDictionary.class]) {
        userInfoContext = [context[@"user info"] mutableCopy];
    } else {
        userInfoContext = [[NSMutableDictionary alloc] init];
    }
    [userInfoContext addEntriesFromDictionary:userInfo];
    context[@"user info"] = userInfoContext;
}

- (NSDictionary *_Nullable)contextUserInfoFromNSExceptionUserInfo:(id)userInfo
{
    if ([userInfo isKindOfClass:NSDictionary.class]) {
        return sentry_sanitize_dictionary(userInfo);
    }

    // SentryCrash/KSCrash write NSException.userInfo with NSString stringWithFormat:@"%@",
    // which produces an OpenStep-style property list for NSDictionary values. Convert it back to
    // a dictionary so unhandled NSExceptions match handled NSExceptions from SentryClient as much
    // as the raw crash report allows.
    if (![userInfo isKindOfClass:NSString.class]) {
        return nil;
    }

    NSString *userInfoString = userInfo;
    if (userInfoString.length == 0 || [userInfoString isEqualToString:@"(null)"]) {
        return nil;
    }

    NSDictionary *parsedUserInfo = nil;
    NSError *parseError = nil;
    if ([self parseNSExceptionUserInfoString:userInfoString
                              intoDictionary:&parsedUserInfo
                                       error:&parseError]) {
        return sentry_sanitize_dictionary(parsedUserInfo);
    }

    SENTRY_LOG_WARN(@"Failed to parse NSException.userInfo from crash report. Falling back to "
                    @"raw string. Error: %@",
        parseError.localizedDescription);
    return @{ @"NSException.userInfo" : userInfoString };
}

- (BOOL)parseNSExceptionUserInfoString:(NSString *)userInfoString
                        intoDictionary:(NSDictionary *_Nullable *_Nonnull)parsedUserInfo
                                 error:(NSError *_Nullable *_Nullable)error
{
    NSData *data = [userInfoString dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        if (error != nil) {
            NSString *errorDescription = @"Could not encode NSException.userInfo string as UTF-8.";
            *error = [NSError errorWithDomain:SentryCrashReportConverterErrorDomain
                                         code:1
                                     userInfo:@{ NSLocalizedDescriptionKey : errorDescription }];
        }
        return NO;
    }

    NSError *propertyListError = nil;
    id propertyList = [NSPropertyListSerialization propertyListWithData:data
                                                                options:NSPropertyListImmutable
                                                                 format:nil
                                                                  error:&propertyListError];
    if (propertyListError != nil) {
        if (error != nil) {
            *error = propertyListError;
        }
        return NO;
    }

    if (![propertyList isKindOfClass:NSDictionary.class]) {
        if (error != nil) {
            NSString *propertyListClass = NSStringFromClass([propertyList class]) ?: @"nil";
            NSString *errorDescription = [NSString
                stringWithFormat:@"Parsed NSException.userInfo is %@ instead of NSDictionary.",
                propertyListClass];
            *error = [NSError errorWithDomain:SentryCrashReportConverterErrorDomain
                                         code:2
                                     userInfo:@{ NSLocalizedDescriptionKey : errorDescription }];
        }
        return NO;
    }

    *parsedUserInfo = propertyList;
    return YES;
}

- (SentryException *)parseNSException
{
    NSString *reason = nil;
    if (self.exceptionContext[@"nsexception"][@"reason"] != nil) {
        reason = self.exceptionContext[@"nsexception"][@"reason"];
    } else if (self.exceptionContext[@"reason"] != nil) {
        reason = self.exceptionContext[@"reason"];
    }

    // The fallback value is best-attempt in case the exception name is not available
    NSString *type = self.exceptionContext[@"nsexception"][@"name"] ?: @"NSException";

    return [[SentryException alloc] initWithValue:reason type:type];
}

- (BOOL)isStackOverflowThread:(NSDictionary *)thread
{
    id stack = thread[@"stack"];
    if (![stack isKindOfClass:NSDictionary.class]) {
        return NO;
    }

    id overflow = ((NSDictionary *)stack)[@"overflow"];
    return [overflow respondsToSelector:@selector(boolValue)] && [overflow boolValue];
}

- (void)enhanceValueFromNotableAddresses:(SentryException *)exception
{
    // Gatekeeper fixes https://github.com/getsentry/sentry-cocoa/issues/231
    if ([self.threads count] == 0 || self.crashedThreadIndex < 0
        || self.crashedThreadIndex >= (NSInteger)[self.threads count]) {
        return;
    }
    NSDictionary *crashedThread = self.threads[self.crashedThreadIndex];

    // Stack overflow crashes can leave unrelated app data near the stack pointer. Don't promote
    // those memory-introspection strings to the exception value.
    if ([self isStackOverflowThread:crashedThread]) {
        SENTRY_LOG_DEBUG(@"Skipping notable address exception value enhancement because "
                         @"crashed thread stack.overflow is true");
        return;
    }

    NSDictionary *_Nullable notableAddresses = crashedThread[@"notable_addresses"];
    NSMutableOrderedSet *reasons = [[NSMutableOrderedSet alloc] init];
    if (nil != notableAddresses) {
        for (id key in notableAddresses) {
            NSDictionary *content = notableAddresses[key];
            if ([content[@"type"] isEqualToString:@"string"] && nil != content[@"value"]) {
                // if there are less than 3 slashes it shouldn't be a filepath
                if ([[content[@"value"] componentsSeparatedByString:@"/"] count] < 3) {
                    [reasons addObject:SENTRY_UNWRAP_NULLABLE(NSString, content[@"value"])];
                }
            }
        }
    }
    if (reasons.count > 0) {
        exception.value =
            [[[reasons array] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]
                componentsJoinedByString:@" > "];
    }
}

/**
 * Returns nonempty string messages in report-field order, skipping missing or malformed values.
 */
- (NSArray<NSString *> *)crashInfoMessagesInImage:(NSDictionary *)binaryImage
{
    NSMutableArray<NSString *> *messages = [[NSMutableArray alloc] initWithCapacity:2];

    for (NSString *key in @[ @"crash_info_message", @"crash_info_message2" ]) {
        NSString *message = binaryImage[key];
        if ([message isKindOfClass:NSString.class] && message.length > 0) {
            [messages addObject:message];
        }
    }

    return messages;
}

- (NSString *_Nullable)libcAssertionMessage
{
    for (NSDictionary *binaryImage in self.binaryImages) {
        NSString *name = binaryImage[@"name"];
        if (![name isKindOfClass:NSString.class]
            || ![name.lastPathComponent isEqualToString:@"libsystem_c.dylib"]) {
            continue;
        }

        for (NSString *message in [self crashInfoMessagesInImage:binaryImage]) {
            if ([message hasPrefix:@"Assertion failed:"]) {
                return message;
            }
        }
    }

    return nil;
}

- (NSArray<NSString *> *)crashInfoMessagesFromBinaryImages
{
    NSMutableArray<NSString *> *crashInfoMessages = [[NSMutableArray alloc] init];

    NSPredicate *libSwiftCore =
        [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
            NSDictionary *binaryImage = object;
            return [binaryImage[@"name"] containsString:@"libswiftCore.dylib"];
        }];
    NSArray *libSwiftCoreBinaryImages =
        [self.binaryImages filteredArrayUsingPredicate:libSwiftCore];

    for (NSDictionary *binaryImage in libSwiftCoreBinaryImages) {
        [crashInfoMessages addObjectsFromArray:[self crashInfoMessagesInImage:binaryImage]];
    }

    return crashInfoMessages;
}

- (SentryMechanism *_Nullable)extractMechanismOfType:(nonnull NSString *)type
                                       signalContext:(nullable NSDictionary *)signalContext
{
    SentryMechanism *mechanism = [[SentryMechanism alloc] initWithType:type];

    // SentryCrash only writes a report from a fatal monitor, so nothing here was handled.
    mechanism.handled = @(NO);

    // The type of a fabricated mach or signal exception is a platform label, not the identity of
    // what went wrong, so it must not split Apple crashes from the same crash on other platforms.
    if ([type isEqualToString:@"mach"] || [type isEqualToString:@"signal"]) {
        mechanism.synthetic = @(YES);
    }

    if (nil != self.exceptionContext[@"mach"]) {
        SentryMechanismContext *meta = [[SentryMechanismContext alloc] init];

        NSMutableDictionary *machException = [[NSMutableDictionary alloc] init];
        [machException setValue:self.exceptionContext[@"mach"][@"exception_name"] forKey:@"name"];
        [machException setValue:self.exceptionContext[@"mach"][@"exception"] forKey:@"exception"];
        [machException setValue:self.exceptionContext[@"mach"][@"subcode"] forKey:@"subcode"];
        [machException setValue:self.exceptionContext[@"mach"][@"code"] forKey:@"code"];
        meta.machException = machException;

        if (signalContext != nil) {
            NSMutableDictionary *signal = [[NSMutableDictionary alloc] init];
            [signal setValue:signalContext[@"signal"] forKey:@"number"];
            [signal setValue:signalContext[@"code"] forKey:@"code"];
            [signal setValue:signalContext[@"code_name"] forKey:@"code_name"];
            [signal setValue:signalContext[@"name"] forKey:@"name"];
            meta.signal = signal;
        }

        mechanism.meta = meta;

        if (nil != self.exceptionContext[@"address"] &&
            [self.exceptionContext[@"address"] integerValue] > 0) {
            mechanism.data = @{
                @"relevant_address" : sentry_formatHexAddress(self.exceptionContext[@"address"])
            };
        }
    }
    return mechanism;
}

- (NSArray *)convertThreads
{
    NSMutableArray *result = [[NSMutableArray alloc] init];
    for (NSInteger threadIndex = 0; threadIndex < (NSInteger)self.threads.count; threadIndex++) {
        SentryThread *thread = [self threadAtIndex:threadIndex];
        if (thread && nil != thread.stacktrace) {
            [result addObject:thread];
        }
    }
    return result;
}

@end
