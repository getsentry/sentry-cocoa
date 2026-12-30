@import SentryTestUtilsObjC;
#import "SentryInternalSerializable.h"
@import _SentryPrivate;
#import "SentryCrashReportConverter.h"
#import "SentryDateUtils.h"
#import "SentrySwift.h"
#import <XCTest/XCTest.h>
#import <signal.h>
#import <stdint.h>
#if !SWIFT_PACKAGE
@import Sentry;
#endif

@interface SentryCrashReportConverterTests : XCTestCase

@property (nonatomic, strong) SentryInAppLogic *inAppLogic;

@end

@implementation SentryCrashReportConverterTests

- (void)setUp
{
    [super setUp];
    self.inAppLogic = [[SentryInAppLogic alloc] initWithInAppIncludes:@[]];
}

- (void)tearDown
{
    [super tearDown];
}

- (SentryEvent *)convertReportWithSavedBacktrace:(id)savedBacktrace
                                     markedCppV2:(BOOL)markedCppV2
                                            type:(NSString *)type
{
    NSMutableDictionary *crash = [@{
        @"threads" : @[ @{
            @"index" : @7,
            @"crashed" : @YES,
            @"backtrace" : @ { @"contents" : @[ @{ @"instruction_addr" : @0x1010 } ] },
            @"registers" : @ { @"basic" : @ { @"pc" : @0x1010 } },
        } ],
        @"error" : @ { @"type" : type },
    } mutableCopy];
    crash[@"last_exception_backtrace"] = savedBacktrace;
    NSDictionary *report = @{
        @"crash" : crash,
        @"user" : markedCppV2 ? @ { @"sentry_cpp_throw_stack" : @YES } : @ { },
        @"binary_images" : @[
            @{ @"name" : @"/thread", @"image_addr" : @0x1000, @"image_size" : @0x100 },
            @{ @"name" : @"/origin", @"image_addr" : @0x2000, @"image_size" : @0x100 },
        ],
    };
    return [[[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic]
        convertReportToEvent];
}

- (void)testCppThrowStackIsSeparateFromTerminationStack
{
    SentryEvent *event = [self convertReportWithSavedBacktrace:@{
        @"contents" : @[
            @{ @"instruction_addr" : @0x2018 },
            @{ @"instruction_addr" : @0x2020 },
        ]
    }
                                                   markedCppV2:YES
                                                          type:@"cpp_exception"];
    SentryException *exception = event.exceptions.firstObject;
    SentryThread *thread = event.threads.firstObject;
    XCTAssertEqualObjects(exception.threadId, thread.threadId);
    XCTAssertEqualObjects(thread.crashed, @YES);
    XCTAssertEqualObjects([exception.stacktrace.frames valueForKey:@"instructionAddress"],
        (@[ @"0x0000000000002020", @"0x0000000000002018" ]));
    XCTAssertEqualObjects(
        thread.stacktrace.frames.lastObject.instructionAddress, @"0x0000000000001010");
    XCTAssertEqualObjects(thread.stacktrace.registers[@"pc"], @"0x0000000000001010");
    XCTAssertEqual(exception.stacktrace.registers.count, 0U);
    XCTAssertEqualObjects([event.debugMeta valueForKey:@"codeFile"], (@[ @"/thread", @"/origin" ]));
}

- (void)testCppThrowStackFallsBackWhenAbsentEmptyOrUnusable
{
    for (id saved in @[
             NSNull.null, @{ }, @{ @"contents" : @[] }, @{ @"contents" : @"invalid" },
             @{ @"contents" : @[ @{ } ] }, @{ @"contents" : @[ @"invalid frame" ] }
         ]) {
        SentryEvent *event =
            [self convertReportWithSavedBacktrace:saved == NSNull.null ? nil : saved
                                      markedCppV2:YES
                                             type:@"cpp_exception"];
        SentryException *exception = event.exceptions.firstObject;
        XCTAssertEqualObjects(exception.stacktrace.frames.lastObject.instructionAddress,
            @"0x0000000000001010", @"saved backtrace: %@", saved);
        XCTAssertEqualObjects(exception.threadId, @7);
    }
}

- (void)testNSException_whenLastExceptionBacktracePresent_shouldUseItForException
{
    // -- Arrange --
    NSDictionary *backtrace = @{
        @"contents" : @[
            @{ @"instruction_addr" : @0x2018 },
            @{ @"instruction_addr" : @0x2020 },
        ]
    };

    // -- Act --
    SentryEvent *event = [self convertReportWithSavedBacktrace:backtrace
                                                   markedCppV2:NO
                                                          type:@"nsexception"];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    SentryThread *thread = event.threads.firstObject;
    XCTAssertEqualObjects(exception.threadId, thread.threadId);
    XCTAssertEqualObjects([exception.stacktrace.frames valueForKey:@"instructionAddress"],
        (@[ @"0x0000000000002020", @"0x0000000000002018" ]));
    XCTAssertEqual(exception.stacktrace.registers.count, 0U);
    XCTAssertEqualObjects(
        thread.stacktrace.frames.lastObject.instructionAddress, @"0x0000000000001010");
    XCTAssertEqualObjects([event.debugMeta valueForKey:@"codeFile"], (@[ @"/thread", @"/origin" ]));
}

- (void)testNSException_whenLastExceptionBacktraceUnusable_shouldUseCrashedThread
{
    for (id saved in @[
             NSNull.null, @{ }, @{ @"contents" : @[] }, @{ @"contents" : @"invalid" },
             @{ @"contents" : @[ @{ } ] }, @{ @"contents" : @[ @"invalid frame" ] }
         ]) {
        // -- Act --
        SentryEvent *event =
            [self convertReportWithSavedBacktrace:saved == NSNull.null ? nil : saved
                                      markedCppV2:NO
                                             type:@"nsexception"];

        // -- Assert --
        SentryException *exception = event.exceptions.firstObject;
        XCTAssertEqualObjects(exception.stacktrace.frames.lastObject.instructionAddress,
            @"0x0000000000001010", @"saved backtrace: %@", saved);
        XCTAssertEqualObjects(exception.threadId, @7);
    }
}

- (void)testUnmarkedOrNonCppReportsIgnoreSavedThrowStack
{
    NSDictionary *saved = @{ @"contents" : @[ @{ @"instruction_addr" : @0x2018 } ] };
    for (SentryEvent *event in @[
             [self convertReportWithSavedBacktrace:saved markedCppV2:NO type:@"cpp_exception"],
             [self convertReportWithSavedBacktrace:saved markedCppV2:YES type:@"signal"],
         ]) {
        SentryException *exception = event.exceptions.firstObject;
        XCTAssertEqualObjects(
            exception.stacktrace.frames.lastObject.instructionAddress, @"0x0000000000001010");
        XCTAssertEqualObjects([event.debugMeta valueForKey:@"codeFile"], (@[ @"/thread" ]));
    }
}

- (void)testConvertReport
{
    NSDictionary *report = [self getCrashReport:@"Fixtures/crash-report-1"];

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    XCTAssertNotNil(event);
    XCTAssertEqualObjects(
        [NSDate dateWithTimeIntervalSince1970:@(1491210797).integerValue], event.timestamp);
    XCTAssertEqual(event.debugMeta.count, (unsigned long)13);
    SentryDebugImage *firstDebugImage = event.debugMeta.firstObject;
    XCTAssertTrue([firstDebugImage.codeFile isEqualToString:@"/var/containers/Bundle/Application/"
                                                            @"94765405-4249-4E20-B1E7-9801C14D5645/"
                                                            @"CrashProbeiOS.app/CrashProbeiOS"]);
    XCTAssertTrue(
        [firstDebugImage.debugID isEqualToString:@"363F8E49-2D2A-3A26-BF90-60D6A8896CF0"]);
    XCTAssertTrue([firstDebugImage.imageAddress isEqualToString:@"0x0000000100034000"]);
    XCTAssertTrue([firstDebugImage.imageVmAddress isEqualToString:@"0x0000000100000000"]);
    XCTAssertEqualObjects(firstDebugImage.imageSize, @(65536));

    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(
        exception.stacktrace.frames.lastObject.instructionAddress, @"0x000000010014caa4");
    XCTAssertEqualObjects(
        exception.stacktrace.frames.lastObject.imageAddress, @"0x0000000100144000");
    XCTAssertEqualObjects(exception.stacktrace.registers[@"x4"], @"0x0000000102468000");
    XCTAssertEqualObjects(exception.stacktrace.registers[@"x9"], @"0x32a77e172fd70062");

    XCTAssertEqual(event.threads.count, (unsigned long)9);

    XCTAssertEqual(event.exceptions.count, (unsigned long)1);
    SentryThread *firstThread = event.threads.firstObject;
    XCTAssertEqualObjects(exception.threadId, firstThread.threadId);
    NSString *code = [NSString
        stringWithFormat:@"%@", [exception.mechanism.meta.signal valueForKeyPath:@"code"]];
    NSString *number = [NSString
        stringWithFormat:@"%@", [exception.mechanism.meta.signal valueForKeyPath:@"number"]];
    NSString *exc = [NSString
        stringWithFormat:@"%@", [exception.mechanism.meta.machException valueForKeyPath:@"name"]];

    XCTAssertEqualObjects(code, @"0");
    XCTAssertEqualObjects(number, @"10");
    XCTAssertEqualObjects(exc, @"EXC_BAD_ACCESS");
    XCTAssertEqualObjects(
        [exception.mechanism.data valueForKeyPath:@"relevant_address"], @"0x0000000102468000");
    XCTAssertNotNil(exception.mechanism.handled);
    XCTAssertFalse(exception.mechanism.handled.boolValue);

    XCTAssertTrue([NSJSONSerialization isValidJSONObject:[event serialize]]);
    XCTAssertNotNil([[event serialize] valueForKeyPath:@"exception.values"]);
    XCTAssertNotNil([[event serialize] valueForKeyPath:@"threads.values"]);

    XCTAssertEqualObjects([event.debugMeta[0].codeFile lastPathComponent], @"CrashProbeiOS");
    XCTAssertEqualObjects([event.debugMeta[1].codeFile lastPathComponent], @"CrashLibiOS");
    XCTAssertEqualObjects([event.debugMeta[2].codeFile lastPathComponent], @"KSCrash");
    XCTAssertEqualObjects(
        [event.debugMeta[3].codeFile lastPathComponent], @"libsystem_pthread.dylib");
    XCTAssertEqualObjects(
        [event.debugMeta[4].codeFile lastPathComponent], @"libsystem_kernel.dylib");
    XCTAssertEqualObjects([event.debugMeta[5].codeFile lastPathComponent], @"libdyld.dylib");
    XCTAssertEqualObjects([event.debugMeta[6].codeFile lastPathComponent], @"libsystem_c.dylib");
    XCTAssertEqualObjects([event.debugMeta[7].codeFile lastPathComponent], @"AVFAudio");
    XCTAssertEqualObjects([event.debugMeta[8].codeFile lastPathComponent], @"Foundation");
    XCTAssertEqualObjects([event.debugMeta[9].codeFile lastPathComponent], @"CoreFoundation");
    XCTAssertEqualObjects([event.debugMeta[10].codeFile lastPathComponent], @"CFNetwork");
    XCTAssertEqualObjects([event.debugMeta[11].codeFile lastPathComponent], @"GraphicsServices");
    XCTAssertEqualObjects([event.debugMeta[12].codeFile lastPathComponent], @"UIKit");
}

/**
 * Reproduces an issue for parsing a recrash report of a customer that leads to a crash.
 * The report contains a string instead of a thread dictionary in crash -> threads.
 * SentryCrashReportConverter expects threads to be a dictionary that contains the details about a
 * thread.
 */
- (void)testRecrashReport_WithThreadIsStringInsteadOfDict
{
    NSDictionary *report = [self getCrashReport:@"Fixtures/recrash-report"];

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // Do only a few basic assertions here. RecrashReport is tested with testUnknownTypeException
    XCTAssertEqual(1, event.exceptions.count);
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(@"EXC_BAD_ACCESS", exception.type);
    XCTAssertEqualObjects(@"Exception 1, Code 3657279596, Subcode 8", exception.value);

    XCTAssertEqual(1, event.threads.count);
    SentryThread *thread = event.threads.firstObject;
    XCTAssertFalse(thread.crashed);
    XCTAssertFalse(thread.current);
    XCTAssertEqual(1, thread.stacktrace.frames.count);
    XCTAssertEqual(21, thread.stacktrace.registers.count);
}

// GH-7888: Converter must not crash when recrash_report is a non-dictionary type.
- (void)testRecrashReport_WithArrayInsteadOfDict_doesNotCrash
{
    NSDictionary *report = @{
        @"crash" : @ {
            @"error" :
                @ { @"type" : @"mach", @"mach" : @ { @"exception_name" : @"EXC_BAD_ACCESS" } },
            @"threads" : @[ @{ @"crashed" : @YES, @"backtrace" : @ { @"contents" : @[] } } ],
        },
        @"binary_images" : @[],
        @"recrash_report" : @[ @"malformed", @"array" ],
    };

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertNotNil(event);
    XCTAssertEqual(1, event.exceptions.count);
}

- (void)testRecrashReport_WithStringInsteadOfDict_doesNotCrash
{
    NSDictionary *report = @{
        @"crash" : @ {
            @"error" :
                @ { @"type" : @"mach", @"mach" : @ { @"exception_name" : @"EXC_BAD_ACCESS" } },
            @"threads" : @[ @{ @"crashed" : @YES, @"backtrace" : @ { @"contents" : @[] } } ],
        },
        @"binary_images" : @[],
        @"recrash_report" : @"unexpected_string",
    };

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertNotNil(event);
    XCTAssertEqual(1, event.exceptions.count);
}

- (void)testRawWithCrashReport
{
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/raw-crash"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    NSDictionary *serializedEvent = [event serialize];

    NSDictionary *eventJson = [self getCrashReport:@"Fixtures/converted-event"];

    __block NSArray *serializedDebugImages
        = ((NSArray *)[serializedEvent valueForKeyPath:@"debug_meta.images"]);

    NSData *data = [NSJSONSerialization dataWithJSONObject:serializedDebugImages
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];

    NSString *jsonString = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];

    XCTAssertNotNil(jsonString);

    NSArray *convertedDebugImages = [((NSArray *)[eventJson valueForKeyPath:@"debug_meta.images"])
        filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(
                                        NSDictionary *evaluatedObject,
                                        __unused NSDictionary<NSString *, id> *bindings) {
            for (NSDictionary *image in serializedDebugImages) {
                if ([image[@"code_file"] isEqualToString:evaluatedObject[@"code_file"]])
                    return true;

                if ([image[@"debug_id"] isEqualToString:evaluatedObject[@"debug_id"]])
                    return true;
            }
            return false;
        }]];
    ;

    XCTAssertEqual(convertedDebugImages.count, serializedDebugImages.count);
    for (NSUInteger i = 0; i < serializedDebugImages.count; i++) {
        [self compareDict:[convertedDebugImages objectAtIndex:i]
                 withDict:[serializedDebugImages objectAtIndex:i]];
    }
}

- (void)testWithFaultyReport
{
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/Crash-faulty-report"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertNil(
        event, "The event should be nil, because the report conversion should have failed.");
}

- (void)testAbort
{
    [self isValidReport:@"Fixtures/Abort"];
}

- (void)testMissingBinary
{
    [self isValidReport:@"Fixtures/Crash-missing-binary-images"];
}

- (void)testMissingCrashError
{
    [self isValidReport:@"Fixtures/Crash-missing-crash-error"];
}

- (void)testMissingThreads
{
    [self isValidReport:@"Fixtures/Crash-missing-crash-threads"];
}

- (void)testMissingCrash
{
    [self isValidReport:@"Fixtures/Crash-missing-crash"];
}

- (void)testMissingUser
{
    [self isValidReport:@"Fixtures/Crash-missing-user"];
}

- (void)testNSException
{
    [self isValidReport:@"Fixtures/NSException"];

    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/NSException"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"NSInvalidArgumentException");
    XCTAssertEqualObjects(exception.value,
        @"-[__NSArrayI objectForKey:]: unrecognized selector sent to instance 0x1e59bc50");
}

- (void)testUnknownTypeException
{
    [self isValidReport:@"Fixtures/UnknownTypeException"];
}

- (void)testNSExceptionWithoutReason
{
    [self isValidReport:@"Fixtures/NSExceptionWithoutReason"];

    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/NSExceptionWithoutReason"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"MyCustomException");
    XCTAssertNil(exception.value);

    NSDictionary *userInfoContext = event.context[@"user info"];
    XCTAssertEqualObjects(userInfoContext[@"detail"], @"Additional information");
}

- (void)testStackoverflow
{
    [self isValidReport:@"Fixtures/StackOverflow"];
}

- (void)testConvertExceptions_whenStackOverflow_shouldIgnoreNotableAddressStrings
{
    // -- Arrange --
    NSString *sensitiveMemoryContents = @"customer email contents from stack memory";
    NSString *diagnosis = @"Generated crash diagnosis";
    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"diagnosis" : diagnosis,
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] },
                @"stack" : @ { @"overflow" : @YES },
                @"notable_addresses" : @ {
                    @"stack@0x1" : @ { @"type" : @"string", @"value" : sensitiveMemoryContents }
                }
            } ],
            @"error" : @ {
                @"type" : @"mach",
                @"mach" : @ {
                    @"exception" : @1,
                    @"exception_name" : @"EXC_BAD_ACCESS",
                    @"code" : @2,
                    @"subcode" : @0
                },
                @"signal" : @ {
                    @"signal" : @10,
                    @"name" : @"SIGBUS",
                    @"code" : @0,
                    @"code_name" : @"BUS_NOOP"
                },
                @"address" : @0
            }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"EXC_BAD_ACCESS");
    XCTAssertFalse([exception.value containsString:sensitiveMemoryContents],
        @"Stack overflow exception value must not include notable address strings. Got: %@",
        exception.value);
    XCTAssertTrue([exception.value containsString:diagnosis],
        @"Crash diagnosis should remain in the exception value. Got: %@", exception.value);
}

- (void)testCPPException
{
    [self isValidReport:@"Fixtures/CPPException"];

    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/CPPException"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    SentryException *exception = event.exceptions.firstObject;

    XCTAssertEqualObjects(exception.value, @"MyException: Something bad happened...");
    XCTAssertEqualObjects(exception.type, @"C++ Exception");
}

- (void)testNXPage
{
    [self isValidReport:@"Fixtures/NX-Page"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/NX-Page"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertNil(exception.stacktrace.frames.lastObject.function);
}

- (void)testReactNative
{
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/ReactNative"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    //    Error: SentryClient: Test throw error
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"Error");
    XCTAssertEqualObjects(exception.value, @"SentryClient: Test throw error");
    [self isValidReport:@"Fixtures/ReactNative"];
}

- (void)testIncomplete
{
    [self isValidReport:@"Fixtures/incomplete"];
}

- (void)testDuplicateFrame
{
    // There are 23 frames in the report but it should remove the duplicate
    [self isValidReport:@"Fixtures/dup-frame"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/dup-frame"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqual(exception.stacktrace.frames.count, (unsigned long)22);
    XCTAssertEqualObjects(exception.value,
        @"-[__NSArrayI objectForKey:]: unrecognized selector sent to instance "
        @"0x1e59bc50");
}

- (void)testNewNSException
{
    [self isValidReport:@"Fixtures/sentry-ios-cocoapods-report-0000000053800000"];
    NSDictionary *rawCrash =
        [self getCrashReport:@"Fixtures/sentry-ios-cocoapods-report-0000000053800000"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.value, @"this is the reason");
}

- (void)testFatalError
{
    [self isValidReport:@"Fixtures/fatal-error-notable-addresses"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/fatal-error-notable-addresses"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.value, @"crash: > fatal error > hello my crash is here");
}

- (void)testFatalErrorBinaryiPhone
{
    [self testFatalErrorBinary:@"Fixtures/fatal-error-binary-images-iphone"
                 expectedValue:@"iOS_Swift/ViewController.swift:53: FatalX error: Hello fatal\n"];
}

- (void)testFatalErrorBinaryMac
{
    [self testFatalErrorBinary:@"Fixtures/fatal-error-binary-images-mac"
                 expectedValue:@"macOS_Swift/ViewController.swift:14: Assertion failed: hello\n"];
}

- (void)testFatalErrorBinarySimulator
{
    [self testFatalErrorBinary:@"Fixtures/fatal-error-binary-images-simulator"
                 expectedValue:@"iOS_Swift/ViewController.swift:53: FatalX error: Hello fatal\n"];
}

- (void)testFatalErrorBinaryMessage2
{
    [self testFatalErrorBinary:@"Fixtures/fatal-error-binary-images-message2"
                 expectedValue:@"iOS_Swift/ViewController.swift:53: FatalX error: Hello fatal\n"];
}

- (void)testFatalErrorBinary:(NSString *)reportPath expectedValue:(NSString *)expectedValue
{
    [self isValidReport:reportPath];
    NSDictionary *rawCrash = [self getCrashReport:reportPath];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.value, expectedValue);
}

- (void)testUserInfo
{
    [self isValidReport:@"Fixtures/fatal-error-notable-addresses"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/fatal-error-notable-addresses"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    reportConverter.userContext = @{
        @"tags" : @ { @"a" : @"b", @"c" : @"d" },
        @"extra" : @ { @"a" : @"b", @"c" : @"d", @"e" : @"f" },
        @"user" : @ {
            @"email" : @"john@apple.com",
            @"data" : @ { @"is_admin" : @(NO) },
            @"id" : @"12341",
            @"username" : @"username"
        }
    };
    SentryEvent *event = [reportConverter convertReportToEvent];
    NSDictionary *serializedUser = @{
        @"email" : @"john@apple.com",
        @"data" : @ { @"is_admin" : @(NO) },
        @"id" : @"12341",
        @"username" : @"username"
    };
    [self compareDict:serializedUser withDict:[event.user serialize]];
    XCTAssertEqual(event.tags.count, (unsigned long)2);
    XCTAssertEqual(event.extra.count, (unsigned long)3);
}

- (void)testTraceContext
{
    [self isValidReport:@"Fixtures/fatal-error-notable-addresses"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/fatal-error-notable-addresses"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    reportConverter.userContext = @{
        @"context" : @ { @"some" : @"context" },
        @"traceContext" : @ { @"trace_id" : @"1234567890", @"span_id" : @"1234567890" }
    };
    SentryEvent *event = [reportConverter convertReportToEvent];
    NSDictionary *expectedContext = @{
        @"some" : @"context",
        @"trace" : @ { @"trace_id" : @"1234567890", @"span_id" : @"1234567890" },
        @"app" : @ { @"in_foreground" : @(YES), @"is_active" : @(NO) }
    };
    [self compareDict:expectedContext withDict:event.context];
    XCTAssertNil(event.context[@"traceContext"]);
}

- (void)testAppContextInForegroundTrue_IsTrue
{
    [self isValidReport:@"Fixtures/fatal-error-notable-addresses"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/fatal-error-notable-addresses"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];
    NSDictionary *expectedContext =
        @{ @"app" : @ { @"in_foreground" : @(YES), @"is_active" : @(NO) } };
    [self compareDict:expectedContext withDict:event.context];
}

- (void)testAppContextInForegroundFalse_IsFalse
{
    NSMutableDictionary *rawCrash =
        [self getCrashReport:@"Fixtures/fatal-error-binary-images-simulator"].mutableCopy;

    NSMutableDictionary *systemDict =
        [[NSMutableDictionary alloc] initWithDictionary:rawCrash[@"system"]];
    NSMutableDictionary *applicationStats =
        [[NSMutableDictionary alloc] initWithDictionary:systemDict[@"application_stats"]];
    applicationStats[@"application_in_foreground"] = @(NO);
    systemDict[@"application_stats"] = applicationStats;
    rawCrash[@"system"] = systemDict;

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertEqual(event.context[@"app"][@"in_foreground"], @(NO));
}

- (void)testAppContextInForegroundNil_IsNil
{
    [self isValidReport:@"Fixtures/fatal-error-binary-images-simulator"];
    NSMutableDictionary *rawCrash =
        [self getCrashReport:@"Fixtures/fatal-error-binary-images-simulator"].mutableCopy;

    NSMutableDictionary *systemDict =
        [[NSMutableDictionary alloc] initWithDictionary:rawCrash[@"system"]];
    NSMutableDictionary *applicationStats =
        [[NSMutableDictionary alloc] initWithDictionary:systemDict[@"application_stats"]];
    applicationStats[@"application_in_foreground"] = nil;
    systemDict[@"application_stats"] = applicationStats;
    rawCrash[@"system"] = systemDict;

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertNil(event.context[@"app"][@"in_foreground"]);
}

- (void)testAppContextIsActiveTrue_IsTrue
{
    [self isValidReport:@"Fixtures/fatal-error-binary-images-simulator"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/fatal-error-binary-images-simulator"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertEqual(event.context[@"app"][@"is_active"], @(YES));
    XCTAssertEqual(event.context[@"app"][@"in_foreground"], @(YES));
}

- (void)testAppContextIsActiveFalse_FromCrashReport
{
    [self isValidReport:@"Fixtures/fatal-error-notable-addresses"];
    NSDictionary *rawCrash = [self getCrashReport:@"Fixtures/fatal-error-notable-addresses"];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertEqual(event.context[@"app"][@"is_active"], @(NO));
    XCTAssertEqual(event.context[@"app"][@"in_foreground"], @(YES));
}

- (void)testAppContextIsActiveFalse_IsFalse
{
    NSMutableDictionary *rawCrash =
        [self getCrashReport:@"Fixtures/fatal-error-binary-images-simulator"].mutableCopy;

    NSMutableDictionary *systemDict =
        [[NSMutableDictionary alloc] initWithDictionary:rawCrash[@"system"]];
    NSMutableDictionary *applicationStats =
        [[NSMutableDictionary alloc] initWithDictionary:systemDict[@"application_stats"]];
    applicationStats[@"application_active"] = @(NO);
    systemDict[@"application_stats"] = applicationStats;
    rawCrash[@"system"] = systemDict;

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertEqual(event.context[@"app"][@"is_active"], @(NO));
}

- (void)testAppContextIsActiveNil_IsNil
{
    [self isValidReport:@"Fixtures/fatal-error-binary-images-simulator"];
    NSMutableDictionary *rawCrash =
        [self getCrashReport:@"Fixtures/fatal-error-binary-images-simulator"].mutableCopy;

    NSMutableDictionary *systemDict =
        [[NSMutableDictionary alloc] initWithDictionary:rawCrash[@"system"]];
    NSMutableDictionary *applicationStats =
        [[NSMutableDictionary alloc] initWithDictionary:systemDict[@"application_stats"]];
    applicationStats[@"application_active"] = nil;
    systemDict[@"application_stats"] = applicationStats;
    rawCrash[@"system"] = systemDict;

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];

    SentryEvent *event = [reportConverter convertReportToEvent];

    XCTAssertNil(event.context[@"app"][@"is_active"]);
}

/**
 * Uses two valid crash reports taken from a simulator, with matching scope data.
 */
- (void)testScopeSync_V1_VS_V2
{
    [self isValidReport:@"Fixtures/crash-report-user-info-scope-v1"];
    [self isValidReport:@"Fixtures/crash-report-user-info-scope-v2"];

    NSDictionary *rawCrashV1 = [self getCrashReport:@"Fixtures/crash-report-user-info-scope-v1"];
    NSDictionary *rawCrashV2 = [self getCrashReport:@"Fixtures/crash-report-user-info-scope-v2"];

    SentryCrashReportConverter *reportConverterV1 =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrashV1 inAppLogic:self.inAppLogic];

    SentryCrashReportConverter *reportConverterV2 =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrashV2 inAppLogic:self.inAppLogic];

    [self compareDict:reportConverterV1.userContext withDict:reportConverterV2.userContext];
}

- (void)testBreadcrumb_FromUserInfo
{
    [self testBreadcrumb:@"Fixtures/breadcrumb"];
}

- (void)testBreadcrumb_FromSDKScope
{
    [self testBreadcrumb:@"Fixtures/breadcrumb_sdk_scope"];
}

- (void)testConvertReport_whenSentrySdkScopeIsNestedInUser_shouldLiftScopeFields
{
    // -- Arrange --
    NSDictionary *mockReport = @{
        @"user" : @ {
            @"release" : @"app@1.0+1",
            @"sentry_sdk_scope" : @ {
                @"dist" : @"crash-e2e-dist",
                @"environment" : @"crash-e2e-environment",
                @"user" : @ { @"id" : @"crash-e2e-scope-user" },
                @"extra" : @ { @"crash_e2e_extra" : @"crash-e2e-extra-value" },
                @"tags" : @ { @"crash_e2e_tag" : @"crash-e2e-tag-value" },
                @"context" : @ { @"crash_e2e" : @ { @"marker" : @"crash-e2e-context" } },
                @"breadcrumbs" : @[ @{
                    @"category" : @"crash-e2e",
                    @"message" : @"crash-e2e-breadcrumb",
                    @"type" : @"debug",
                    @"level" : @"info"
                } ]
            }
        },
        @"crash" : @ { @"threads" : @[], @"error" : @ { @"type" : @"signal" } },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    XCTAssertEqualObjects(event.releaseName, @"app@1.0+1");
    XCTAssertEqualObjects(event.dist, @"crash-e2e-dist");
    XCTAssertEqualObjects(event.environment, @"crash-e2e-environment");
    XCTAssertEqualObjects(event.user.userId, @"crash-e2e-scope-user");
    XCTAssertEqualObjects(event.extra[@"crash_e2e_extra"], @"crash-e2e-extra-value");
    XCTAssertEqualObjects(event.tags[@"crash_e2e_tag"], @"crash-e2e-tag-value");
    XCTAssertEqualObjects(event.context[@"crash_e2e"][@"marker"], @"crash-e2e-context");
    XCTAssertEqual(event.breadcrumbs.count, 1u);
    XCTAssertEqualObjects(event.breadcrumbs.firstObject.category, @"crash-e2e");
    XCTAssertEqualObjects(event.breadcrumbs.firstObject.message, @"crash-e2e-breadcrumb");
    XCTAssertNil(reportConverter.userContext[@"sentry_sdk_scope"]);
}

#pragma mark private helper

- (NSDictionary *)nsexceptionReportWithReason:(NSString *)reason diagnosis:(NSString *)diagnosis
{
    NSMutableDictionary *crash = [@{
        @"threads" : @[ @{
            @"index" : @0,
            @"crashed" : @YES,
            @"current_thread" : @YES,
            @"backtrace" : @ { @"contents" : @[] }
        } ],
        @"error" : @ {
            @"type" : @"nsexception",
            @"reason" : reason,
            @"nsexception" : @ { @"name" : @"NSInvalidArgumentException", @"reason" : reason }
        }
    } mutableCopy];
    if (diagnosis != nil) {
        crash[@"diagnosis"] = diagnosis;
    }

    return @{
        @"crash" : crash,
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };
}

- (SentryEvent *)eventFromNSExceptionUserInfo:(id)userInfo
{
    return [self eventFromNSExceptionUserInfo:userInfo context:nil];
}

- (SentryEvent *)eventFromNSExceptionUserInfo:(id)userInfo context:(NSDictionary *)context
{
    NSMutableDictionary *nsexception =
        [@{ @"name" : @"NSInvalidArgumentException", @"reason" : @"Crash E2E uncaught NSException" }
            mutableCopy];
    if (userInfo != nil) {
        nsexception[@"userInfo"] = userInfo;
    }

    NSMutableDictionary *mockReport = [@{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ { @"type" : @"nsexception", @"nsexception" : nsexception }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    } mutableCopy];
    if (context != nil) {
        mockReport[@"sentry_sdk_scope"] = @{ @"context" : context };
    }

    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    XCTAssertNotNil(event);
    return event;
}

- (void)isValidReport:(NSString *)path
{
    NSDictionary *report = [self getCrashReport:path];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    XCTAssertTrue([NSJSONSerialization isValidJSONObject:[event serialize]]);
}

- (void)compareDict:(NSDictionary *)one withDict:(NSDictionary *)two
{
    XCTAssertEqual([one allKeys].count, [two allKeys].count, @"one: %@, two: %@", one, two);
    for (NSString *key in [one allKeys]) {
        if ([[one valueForKey:key] isKindOfClass:NSString.class] &&
            [[one valueForKey:key] hasPrefix:@"0x"]) {
            unsigned long long result1;
            unsigned long long result2;
            [[NSScanner scannerWithString:[one valueForKey:key]] scanHexLongLong:&result1];
            [[NSScanner scannerWithString:[two valueForKey:key]] scanHexLongLong:&result2];
            XCTAssertEqual(result1, result2);
        } else if ([[one valueForKey:key] isKindOfClass:NSArray.class]) {
            NSArray *oneArray = [one valueForKey:key];
            NSArray *twoArray = [two valueForKey:key];
            for (NSUInteger i = 0; i < oneArray.count; i++) {
                [self compareDict:[oneArray objectAtIndex:i] withDict:[twoArray objectAtIndex:i]];
            }
        } else if ([[one valueForKey:key] isKindOfClass:NSDictionary.class]) {
            [self compareDict:[one valueForKey:key] withDict:[two valueForKey:key]];
        } else {
            XCTAssertEqualObjects([one valueForKey:key], [two valueForKey:key]);
        }
    }
}

- (NSDictionary *)getCrashReport:(NSString *)path
{
    NSString *jsonPath = [SentryTestResourceBundle(self.class) pathForResource:path ofType:@"json"];
    if (jsonPath == nil) {
        XCTFail(@"Was unable to find crash report in resources for path: '%@'", path);
        return @{ };
    }
    NSData *jsonData = [NSData dataWithContentsOfURL:[NSURL fileURLWithPath:jsonPath]];
    return [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
}

- (void)printJson:(SentryEvent *)event
{
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:[event serialize]
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:nil];

    NSLog(@"%@",
        [NSString stringWithFormat:@"%@",
            [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding]]);
}

- (void)testBreadcrumb:(NSString *)reportPath
{
    [self isValidReport:reportPath];
    NSDictionary *rawCrash = [self getCrashReport:reportPath];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:rawCrash inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    XCTAssertEqualObjects(event.breadcrumbs.firstObject.category, @"ui.lifecycle");
    XCTAssertEqualObjects(event.breadcrumbs.firstObject.type, @"navigation");
    XCTAssertEqual(event.breadcrumbs.firstObject.level, kSentryLevelInfo);
    XCTAssertEqualObjects(
        [event.breadcrumbs.firstObject.data objectForKey:@"screen"], @"UIInputWindowController");

    NSDate *date = sentry_fromIso8601String(@"2020-02-06T01:00:32Z");
    XCTAssertEqual(event.breadcrumbs.firstObject.timestamp, date);
}

- (void)testBreadcrumbWithNilCategory_ShouldFallbackToDefaultCategory
{
    // -- Arrange --
    // Create a crash report with a breadcrumb that has nil category
    // This tests the null handling: if (!storedCrumb[@"category"]) { continue; }
    NSDictionary *mockReport = @{
        @"user" : @ {
            @"breadcrumbs" : @[
                @{
                    // Missing category key should cause breadcrumb to fallback to default category
                    @"message" : @"test message",
                    @"timestamp" : @"2020-02-06T01:00:32Z"
                },
                @{
                    @"category" : @"valid_category", // valid breadcrumb should be included
                    @"message" : @"valid message",
                    @"timestamp" : @"2020-02-06T01:00:33Z"
                }
            ]
        },
        @"crash" : @ { @"threads" : @[], @"error" : @ { @"type" : @"signal" } },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    XCTAssertEqual(event.breadcrumbs.count, 2);
    XCTAssertEqualObjects(event.breadcrumbs.firstObject.category, @"default");
    XCTAssertEqualObjects(event.breadcrumbs.firstObject.message, @"test message");
    XCTAssertEqualObjects(
        event.breadcrumbs.firstObject.timestamp, sentry_fromIso8601String(@"2020-02-06T01:00:32Z"));

    XCTAssertEqualObjects(event.breadcrumbs.lastObject.category, @"valid_category");
    XCTAssertEqualObjects(event.breadcrumbs.lastObject.message, @"valid message");
    XCTAssertEqualObjects(
        event.breadcrumbs.lastObject.timestamp, sentry_fromIso8601String(@"2020-02-06T01:00:33Z"));
}

- (void)testThreadWithNonNumberIndex_ShouldReturnNil
{
    // -- Arrange --
    // Test with string index - should be rejected and logged
    NSDictionary *mockReportStringIndex = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @"invalid_string", // non-NSNumber index should cause thread to be nil
                @"crashed" : @NO,
                @"current_thread" : @NO,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ { @"type" : @"signal" }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReportStringIndex
                                                inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    // Should have no threads since the thread with string index gets filtered out
    XCTAssertEqual(event.threads.count, 0);
}

- (void)testThreadWithNilIndex_ShouldBeAllowed
{
    // -- Arrange --
    // Test with missing index - should be allowed (for recrash reports)
    NSDictionary *mockReportNilIndex = @{
        @"crash" : @ {
            @"threads" : @[ @{
                // Missing index key should be allowed
                @"crashed" : @NO,
                @"current_thread" : @NO,
                @"backtrace" : @ {
                    @"contents" : @[ @{
                        @"instruction_addr" : @0x1000,
                        @"symbol_addr" : @0x1000,
                    } ]
                }
            } ],
            @"error" : @ { @"type" : @"signal" }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReportNilIndex
                                                inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    // Should have 1 thread since missing index is now allowed (for recrash reports)
    XCTAssertEqual(event.threads.count, 1);
    XCTAssertNil(event.threads.firstObject.threadId);
    XCTAssertEqual(event.threads.firstObject.isMain.boolValue, NO);
}

- (void)testLegacyAsyncStackTraceMarker_whenConvertingPersistedReport_shouldPreserveStackStart
{
    // -- Arrange --
    NSDictionary *report = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @NO,
                @"current_thread" : @NO,
                @"backtrace" : @ {
                    @"contents" : @[
                        @{ @"instruction_addr" : @0x1000, @"symbol_addr" : @0x1000 },
                        @{ @"instruction_addr" : @(UINTPTR_MAX - 1234) },
                        @{ @"instruction_addr" : @0x2000, @"symbol_addr" : @0x2000 },
                    ]
                }
            } ],
            @"error" : @ { @"type" : @"signal" }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    NSArray<SentryFrame *> *frames = event.threads.firstObject.stacktrace.frames;
    XCTAssertEqual(frames.count, 2);
    XCTAssertNil(frames.firstObject.stackStart);
    XCTAssertEqualObjects(frames.lastObject.stackStart, @YES);
}

- (void)testThreadWithInvalidIndexTypes_ShouldReturnNil
{
    // Test various invalid index types
    NSArray *invalidIndexes = @[
        @{ @"some" : @"dictionary" }, // Dictionary
        @[ @"array" ], // Array
        [NSDate date], // Date
        [NSNull null] // NSNull
    ];

    for (id invalidIndex in invalidIndexes) {
        // -- Arrange --
        NSDictionary *mockReport = @{
            @"crash" : @ {
                @"threads" : @[ @{
                    @"index" : invalidIndex,
                    @"crashed" : @NO,
                    @"current_thread" : @NO,
                    @"backtrace" : @ { @"contents" : @[] }
                } ],
                @"error" : @ { @"type" : @"signal" }
            },
            @"binary_images" : @[],
            @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
        };

        // -- Act --
        SentryCrashReportConverter *reportConverter =
            [[SentryCrashReportConverter alloc] initWithReport:mockReport
                                                    inAppLogic:self.inAppLogic];
        SentryEvent *event = [reportConverter convertReportToEvent];

        // -- Assert --
        XCTAssertEqual(event.threads.count, 0,
            @"Thread with invalid index type %@ should be filtered out", [invalidIndex class]);
    }
}

- (void)testNotableAddressesWithNilValue_ShouldBeSkipped
{
    // -- Arrange --
    // Create a crash report with notable addresses where some values are nil
    // This tests the null handling: SENTRY_UNWRAP_NULLABLE(NSString, content[@"value"])
    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] },
                @"notable_addresses" : @ {
                    @"address1" : @ {
                        @"type" : @"string"
                        // Missing value key should be skipped
                    },
                    @"address2" : @ {
                        @"type" : @"string",
                        @"value" : @"valid_reason" // valid value should be included
                    },
                    @"address3" : @ {
                        @"type" : @"other", // non-string type should be skipped
                        @"value" : @"should_be_ignored"
                    }
                }
            } ],
            @"error" : @ { @"type" : @"signal" }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    // Should not crash when notable address values are nil
    // Exception value should only contain the valid notable address value
    XCTAssertNotNil(event);
    XCTAssertEqual(event.exceptions.count, 1);
    // The null handling ensures only valid string values are processed
}

- (void)testNSException_whenCrashInfoMessagePresent_shouldPreserveOriginalReason
{
    // -- Arrange --
    NSString *nsexceptionReason
        = @"-[UITargetedPreview initWithView:]: unrecognized selector sent to instance 0x1234";
    NSString *unrelatedCrashInfo
        = @"SWIFT TASK CONTINUATION MISUSE: getImage(url:) leaked its continuation";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"nsexception",
                @"nsexception" :
                    @ { @"name" : @"NSInvalidArgumentException", @"reason" : nsexceptionReason }
            }
        },
        @"binary_images" : @[ @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"image_addr" : @0x1000,
            @"image_size" : @0x1000,
            @"crash_info_message" : unrelatedCrashInfo
        } ],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"NSInvalidArgumentException");
    XCTAssertTrue([exception.value containsString:nsexceptionReason],
        @"NSException value should contain the original reason, not the crash_info_message. "
        @"Got: %@",
        exception.value);
    XCTAssertFalse([exception.value containsString:unrelatedCrashInfo],
        @"NSException value must not be replaced by an unrelated crash_info_message. Got: %@",
        exception.value);
    // crash_info_message is preserved in mechanism.data per Exception Interface
    NSArray<NSString *> *messages = exception.mechanism.data[@"crash_info_messages"];
    XCTAssertEqual(messages.count, 1u);
    XCTAssertEqualObjects(messages.firstObject, unrelatedCrashInfo);
}

- (void)testNSExceptionWithUserInfo_shouldAddUserInfoToEventContext
{
    // -- Arrange --
    NSString *userInfo = @"{\n    scenario = ns-exception;\n    customer = sentry;\n}";

    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo];

    // -- Assert --
    NSDictionary *userInfoContext = event.context[@"user info"];
    XCTAssertEqualObjects(userInfoContext[@"scenario"], @"ns-exception");
    XCTAssertEqualObjects(userInfoContext[@"customer"], @"sentry");
}

- (void)testNSExceptionUserInfo_whenUserInfoIsNonParseableString_shouldAddRawStringToContext
{
    // -- Arrange --
    NSString *userInfo = @"{ this is not valid OpenStep";

    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo];

    // -- Assert --
    NSDictionary *userInfoContext = event.context[@"user info"];
    XCTAssertEqualObjects(userInfoContext[@"NSException.userInfo"], userInfo);
}

- (void)
    testNSExceptionUserInfo_whenUserInfoIsValidNonDictionaryPropertyList_shouldAddRawStringToContext
{
    // -- Arrange --
    NSString *userInfo = @"(\n    one,\n    two\n)";

    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo];

    // -- Assert --
    NSDictionary *userInfoContext = event.context[@"user info"];
    XCTAssertEqualObjects(userInfoContext[@"NSException.userInfo"], userInfo);
}

- (void)testNSExceptionUserInfo_whenUserInfoIsDictionary_shouldAddUserInfoToContext
{
    // -- Arrange --
    NSDictionary *userInfo = @{ @"dictionaryKey" : @"dictionaryValue" };

    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo];

    // -- Assert --
    NSDictionary *userInfoContext = event.context[@"user info"];
    XCTAssertEqualObjects(userInfoContext[@"dictionaryKey"], @"dictionaryValue");
}

- (void)testNSExceptionUserInfo_whenExistingUserInfoContext_shouldMergeIntoContext
{
    // -- Arrange --
    NSString *userInfo = @"{\n    crashKey = crashValue;\n    sharedKey = crashValue;\n}";
    NSDictionary *existingContext =
        @{ @"user info" : @ { @"scopeKey" : @"scopeValue", @"sharedKey" : @"scopeValue" } };

    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo context:existingContext];

    // -- Assert --
    NSDictionary *userInfoContext = event.context[@"user info"];
    XCTAssertEqualObjects(userInfoContext[@"scopeKey"], @"scopeValue");
    XCTAssertEqualObjects(userInfoContext[@"crashKey"], @"crashValue");
    XCTAssertEqualObjects(userInfoContext[@"sharedKey"], @"crashValue");
}

- (void)testNSExceptionUserInfo_whenExistingUserInfoContextIsWrongType_shouldReplaceWithUserInfo
{
    // -- Arrange --
    NSString *userInfo = @"{\n    crashKey = crashValue;\n}";
    NSDictionary *existingContext = @{ @"user info" : @"not a dictionary" };

    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo context:existingContext];

    // -- Assert --
    id userInfoContext = event.context[@"user info"];
    XCTAssertTrue([userInfoContext isKindOfClass:NSDictionary.class]);
    XCTAssertEqualObjects(((NSDictionary *)userInfoContext)[@"crashKey"], @"crashValue");
}

- (void)testNSExceptionUserInfo_whenUserInfoIsNullStringOrEmptyString_shouldNotAddContext
{
    for (NSString *userInfo in @[ @"(null)", @"" ]) {
        // -- Act --
        SentryEvent *event = [self eventFromNSExceptionUserInfo:userInfo];

        // -- Assert --
        XCTAssertNil(
            event.context[@"user info"], @"Expected no user info context for %@", userInfo);
    }
}

- (void)testNSExceptionUserInfo_whenUserInfoIsMissing_shouldNotAddContext
{
    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:nil];

    // -- Assert --
    XCTAssertNil(event.context[@"user info"]);
}

- (void)testNSExceptionUserInfo_whenUserInfoIsWrongType_shouldNotAddContext
{
    // -- Act --
    SentryEvent *event = [self eventFromNSExceptionUserInfo:@42];

    // -- Assert --
    XCTAssertNil(event.context[@"user info"]);
}

- (void)testNSException_whenNoCrashInfoMessage_shouldKeepReason
{
    // -- Arrange --
    NSString *nsexceptionReason = @"Object was deallocated unexpectedly";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"nsexception",
                @"nsexception" : @ {
                    @"name" : @"NSInternalInconsistencyException",
                    @"reason" : nsexceptionReason
                }
            }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"NSInternalInconsistencyException");
    XCTAssertTrue([exception.value containsString:nsexceptionReason]);
}

- (void)testNSException_whenMultipleCrashInfoMessages_shouldPreserveAllInMechanismData
{
    // -- Arrange --
    NSString *nsexceptionReason = @"Object deallocated";
    NSString *crashInfo1 = @"SWIFT TASK CONTINUATION MISUSE: func1 leaked";
    NSString *crashInfo2 = @"SWIFT TASK CONTINUATION MISUSE: func2 leaked";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"nsexception",
                @"nsexception" :
                    @ { @"name" : @"NSInvalidArgumentException", @"reason" : nsexceptionReason }
            }
        },
        @"binary_images" : @[ @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"image_addr" : @0x1000,
            @"image_size" : @0x1000,
            @"crash_info_message" : crashInfo1,
            @"crash_info_message2" : crashInfo2
        } ],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    NSArray<NSString *> *messages = exception.mechanism.data[@"crash_info_messages"];
    XCTAssertEqual(
        messages.count, 2u, @"Should preserve both crash_info_message and crash_info_message2");
    XCTAssertEqualObjects(messages[0], crashInfo1);
    XCTAssertEqualObjects(messages[1], crashInfo2);
}

- (void)testCPPException_whenCrashInfoMessagePresent_shouldPreserveOriginalValue
{
    // -- Arrange --
    NSString *unrelatedCrashInfo
        = @"SWIFT TASK CONTINUATION MISUSE: someFunc() leaked its continuation";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"cpp_exception",
                @"cpp_exception" : @ { @"name" : @"std::runtime_error" },
                @"reason" : @"Something bad happened"
            }
        },
        @"binary_images" : @[ @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"image_addr" : @0x1000,
            @"image_size" : @0x1000,
            @"crash_info_message" : unrelatedCrashInfo
        } ],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"C++ Exception");
    XCTAssertTrue([exception.value containsString:@"Something bad happened"],
        @"C++ exception value should preserve the original reason. Got: %@", exception.value);
    XCTAssertFalse([exception.value containsString:unrelatedCrashInfo],
        @"C++ exception value must not be replaced by an unrelated crash_info_message. Got: %@",
        exception.value);
    NSArray<NSString *> *messages = exception.mechanism.data[@"crash_info_messages"];
    XCTAssertEqual(messages.count, 1u);
    XCTAssertEqualObjects(messages.firstObject, unrelatedCrashInfo);
}

- (void)testMachException_whenCrashInfoMessagePresent_shouldOverrideValue
{
    // -- Arrange --
    NSString *crashInfoMessage
        = @"MyApp/ViewController.swift:42: Fatal error: Index out of range\n";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"mach",
                @"mach" : @ {
                    @"exception" : @10,
                    @"exception_name" : @"EXC_CRASH",
                    @"code" : @0,
                    @"subcode" : @0
                }
            }
        },
        @"binary_images" : @[ @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"image_addr" : @0x1000,
            @"image_size" : @0x1000,
            @"crash_info_message" : crashInfoMessage
        } ],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"EXC_CRASH");
    XCTAssertTrue([exception.value containsString:crashInfoMessage],
        @"Mach exception value should be overridden by crash_info_message for fatalError crashes. "
        @"Got: %@",
        exception.value);
}

- (void)testSignalException_whenCrashInfoMessagePresent_shouldOverrideValue
{
    // -- Arrange --
    NSString *crashInfoMessage = @"Assertion failed: precondition check\n";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"signal",
                @"signal" : @ { @"signal" : @6, @"code" : @0, @"name" : @"SIGABRT" }
            }
        },
        @"binary_images" : @[ @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"image_addr" : @0x1000,
            @"image_size" : @0x1000,
            @"crash_info_message" : crashInfoMessage
        } ],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.type, @"SIGABRT");
    XCTAssertTrue([exception.value containsString:crashInfoMessage],
        @"Signal exception value should be overridden by crash_info_message. Got: %@",
        exception.value);
}

- (SentryException *)exceptionForSignal:(int)signalNumber
                                  image:(NSString *)imageName
                                message:(id)message
                          swiftMessages:(NSArray<NSDictionary *> *)swiftImages
{
    return [self exceptionForSignal:signalNumber
                       binaryImages:[swiftImages arrayByAddingObject:@{
                           @"name" : imageName,
                           @"crash_info_message2" : message
                       }]
                   notableAddresses:@{ }];
}

- (SentryException *)exceptionForSignal:(int)signalNumber
                           binaryImages:(NSArray<NSDictionary *> *)images
                       notableAddresses:(NSDictionary *)notableAddresses
{
    NSDictionary *report = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"backtrace" : @ { @"contents" : @[] },
                @"notable_addresses" : notableAddresses
            } ],
            @"error" : @ {
                @"type" : @"signal",
                @"signal" : @ { @"signal" : @(signalNumber), @"code" : @0 }
            }
        },
        @"binary_images" : images
    };
    SentryCrashReportConverter *converter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    return [converter convertReportToEvent].exceptions.firstObject;
}

- (void)testSignalContext_whenNotADictionary_shouldTreatItAsMissing
{
    for (NSString *type in @[ @"signal", @"mach" ]) {
        for (id malformedSignal in @[ NSNull.null, @[ @6 ] ]) {
            NSDictionary *report = @{
                @"crash" : @ {
                    @"error" : @ {
                        @"type" : type,
                        @"signal" : malformedSignal,
                        @"mach" : @ {
                            @"exception_name" : @"EXC_CRASH",
                            @"exception" : @10,
                            @"code" : @0,
                            @"subcode" : @0
                        }
                    }
                },
                @"binary_images" : @[ @{
                    @"name" : @"libsystem_c.dylib",
                    @"crash_info_message" : @"Assertion failed: stale"
                } ]
            };
            SentryCrashReportConverter *converter =
                [[SentryCrashReportConverter alloc] initWithReport:report
                                                        inAppLogic:self.inAppLogic];
            SentryException *exception = [converter convertReportToEvent].exceptions.firstObject;
            XCTAssertEqualObjects(
                exception.type, [type isEqual:@"signal"] ? @"Signal Exception" : @"EXC_CRASH");
            XCTAssertFalse([exception.value containsString:@"Assertion failed:"]);
            XCTAssertNil(exception.mechanism.meta.signal);
        }
    }
}

- (void)testSIGABRT_whenFirstSwiftMessageIsUnusable_shouldUseSecondMessage
{
    NSString *diagnostic = @"Fatal error: missing inventory";
    for (id firstMessage in @[ @"", NSNull.null ]) {
        NSDictionary *swiftImage = @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"crash_info_message" : firstMessage,
            @"crash_info_message2" : diagnostic
        };
        SentryException *exception = [self exceptionForSignal:SIGABRT
                                                        image:@"/usr/lib/system/libsystem_c.dylib"
                                                      message:NSNull.null
                                                swiftMessages:@[ swiftImage ]];
        XCTAssertEqualObjects(exception.value, diagnostic);
    }
}

- (void)testSIGABRT_whenNeitherMessageIsUsable_shouldKeepGenericValue
{
    NSDictionary *swiftImage = @{
        @"name" : @"/usr/lib/swift/libswiftCore.dylib",
        @"crash_info_message" : @"",
        @"crash_info_message2" : NSNull.null
    };
    SentryException *exception = [self exceptionForSignal:SIGABRT
                                                    image:@"/usr/lib/system/libsystem_c.dylib"
                                                  message:NSNull.null
                                            swiftMessages:@[ swiftImage ]];
    XCTAssertEqualObjects(exception.value, @"Signal 6, Code 0");
}

- (void)testSIGABRT_whenLibcAssertionAndSwiftWarning_shouldPreferAssertion
{
    // -- Arrange --
    NSString *assertion
        = @"Assertion failed: (stock > 0), function dequeue, file queue.c, line 42.";
    NSDictionary *swiftImage = @{
        @"name" : @"/usr/lib/swift/libswiftCore.dylib",
        @"crash_info_message" : @"Unrelated runtime warning"
    };

    // -- Act --
    SentryException *exception = [self exceptionForSignal:SIGABRT
                                                    image:@"/usr/lib/system/libsystem_c.dylib"
                                                  message:assertion
                                            swiftMessages:@[ swiftImage ]];

    // -- Assert --
    XCTAssertEqualObjects(exception.value, assertion);
}

- (void)testSIGABRT_whenLibcHasGenericMessageBeforeAssertion_shouldSelectAssertion
{
    NSString *assertion = @"Assertion failed: (stock > 0)";
    NSDictionary *image = @{
        @"name" : @"/usr/lib/system/libsystem_c.dylib",
        @"crash_info_message" : @"abort() called",
        @"crash_info_message2" : assertion
    };
    SentryException *exception = [self exceptionForSignal:SIGABRT
                                             binaryImages:@[ image ]
                                         notableAddresses:@{ }];
    XCTAssertEqualObjects(exception.value, assertion);
}

- (void)testSIGABRT_whenLibcAssertionAndNotableAddress_shouldPreferAssertion
{
    NSString *assertion = @"Assertion failed: (stock > 0)";
    NSDictionary *image =
        @{ @"name" : @"/usr/lib/system/libsystem_c.dylib", @"crash_info_message" : assertion };
    NSDictionary *addresses =
        @{ @"x0" : @ { @"type" : @"string", @"value" : @"incidental string" } };

    SentryException *withoutAssertion = [self exceptionForSignal:SIGABRT
                                                    binaryImages:@[]
                                                notableAddresses:addresses];
    SentryException *withAssertion = [self exceptionForSignal:SIGABRT
                                                 binaryImages:@[ image ]
                                             notableAddresses:addresses];

    XCTAssertEqualObjects(withoutAssertion.value, @"incidental string");
    XCTAssertEqualObjects(withAssertion.value, assertion);
}

- (void)testSignal_whenImageMessageDoesNotExplainCrash_shouldKeepGenericValue
{
    // -- Arrange --
    NSString *libc = @"/usr/lib/system/libsystem_c.dylib";
    NSString *assertion = @"Assertion failed: (stock > 0)";

    // -- Act & Assert --
    XCTAssertEqualObjects(
        [self exceptionForSignal:SIGSEGV image:libc message:assertion swiftMessages:@[]].value,
        @"Signal 11, Code 0");
    XCTAssertEqualObjects([self exceptionForSignal:SIGABRT
                                             image:libc
                                           message:@"abort() called"
                                     swiftMessages:@[]]
                              .value,
        @"Signal 6, Code 0");
    XCTAssertEqualObjects(
        [self exceptionForSignal:SIGABRT image:@"MyApp" message:assertion swiftMessages:@[]].value,
        @"Signal 6, Code 0");
}

- (void)testUserException_whenCrashInfoMessagePresent_shouldPreserveOriginalReason
{
    // -- Arrange --
    // User-reported exceptions come from SentrySDK.capture(error:) / capture(exception:).
    // Their reason is always authoritative and must not be overwritten by a stale
    // crash_info_message that may have been left in libswiftCore's shared __crash_info buffer.
    NSString *userReason = @"CustomError: User triggered this error";
    NSString *unrelatedCrashInfo
        = @"SWIFT TASK CONTINUATION MISUSE: fetchData() leaked its continuation";

    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"user",
                @"reason" : userReason,
                @"user_reported" : @ { @"name" : @"CustomError" }
            }
        },
        @"binary_images" : @[ @{
            @"name" : @"/usr/lib/swift/libswiftCore.dylib",
            @"image_addr" : @0x1000,
            @"image_size" : @0x1000,
            @"crash_info_message" : unrelatedCrashInfo
        } ],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertTrue([exception.value containsString:@"User triggered this error"],
        @"User-reported exception value should preserve the original reason. Got: %@",
        exception.value);
    XCTAssertFalse([exception.value containsString:unrelatedCrashInfo],
        @"User-reported exception value must not be replaced by an unrelated crash_info_message. "
        @"Got: %@",
        exception.value);
    NSArray<NSString *> *messages = exception.mechanism.data[@"crash_info_messages"];
    XCTAssertEqual(messages.count, 1u);
    XCTAssertEqualObjects(messages.firstObject, unrelatedCrashInfo);
}

#pragma mark - mechanism.synthetic

- (void)testMachException_shouldBeSynthetic
{
    // -- Act --
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/crash-report-1"];

    // -- Assert --
    XCTAssertEqualObjects(exception.mechanism.type, @"mach");
    XCTAssertEqualObjects(exception.mechanism.synthetic, @(YES));
}

- (void)testSignalException_shouldBeSynthetic
{
    // -- Act --
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/Abort"];

    // -- Assert --
    XCTAssertEqualObjects(exception.mechanism.type, @"signal");
    XCTAssertEqualObjects(exception.mechanism.synthetic, @(YES));
}

- (void)testNSException_shouldNotBeSynthetic
{
    // -- Act --
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/NSException"];

    // -- Assert --
    // An NSException was really thrown, so its type is genuine identity.
    XCTAssertEqualObjects(exception.mechanism.type, @"nsexception");
    XCTAssertNil(exception.mechanism.synthetic);
}

- (void)testCPPException_shouldNotBeSynthetic
{
    // -- Act --
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/CPPException"];

    // -- Assert --
    XCTAssertEqualObjects(exception.mechanism.type, @"cpp_exception");
    XCTAssertNil(exception.mechanism.synthetic);
}

- (void)testUserReportedException_shouldNotBeSynthetic
{
    // -- Act --
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/ReactNative"];

    // -- Assert --
    // The type of a user-reported exception is supplied by the caller and is genuine.
    XCTAssertEqualObjects(exception.mechanism.type, @"user");
    XCTAssertNil(exception.mechanism.synthetic);
}

- (void)testSignalWithoutMachContext_shouldStillSetSyntheticAndHandled
{
    // -- Act --
    // crash-sigterm has no mach context, which used to leave both flags unset.
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/crash-sigterm"];

    // -- Assert --
    XCTAssertEqualObjects(exception.mechanism.type, @"signal");
    XCTAssertEqualObjects(exception.mechanism.synthetic, @(YES));
    XCTAssertEqualObjects(exception.mechanism.handled, @(NO));
    XCTAssertNil(exception.mechanism.meta.machException);
}

- (void)testSyntheticMachException_shouldKeepSignalAndMachDetailOnMeta
{
    // -- Act --
    // Dropping the type from grouping must not drop the underlying detail.
    SentryException *exception = [self firstExceptionOfReport:@"Fixtures/crash-report-1"];

    // -- Assert --
    XCTAssertEqualObjects(exception.mechanism.synthetic, @(YES));
    XCTAssertEqualObjects(exception.mechanism.meta.machException[@"name"], @"EXC_BAD_ACCESS");
    NSString *signalNumber =
        [NSString stringWithFormat:@"%@", exception.mechanism.meta.signal[@"number"]];
    XCTAssertEqualObjects(signalNumber, @"10");
}

- (void)testConvertExceptions_whenNSExceptionReasonExceedsMaxLength_shouldTruncateValue
{
    // -- Arrange --
    NSString *reason = [@"" stringByPaddingToLength:SentryMaxCrashExceptionValueLength + 1
                                         withString:@"a"
                                    startingAtIndex:0];
    NSDictionary *mockReport = [self nsexceptionReportWithReason:reason diagnosis:nil];

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqual(exception.value.length, SentryMaxCrashExceptionValueLength);
    XCTAssertTrue([reason hasPrefix:exception.value]);
}

- (void)testConvertExceptions_whenNSExceptionReasonFitsMaxLength_shouldKeepValue
{
    // -- Arrange --
    NSString *reason = [@"" stringByPaddingToLength:SentryMaxCrashExceptionValueLength
                                         withString:@"b"
                                    startingAtIndex:0];
    NSDictionary *mockReport = [self nsexceptionReportWithReason:reason diagnosis:nil];

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqualObjects(exception.value, reason);
}

- (void)testConvertExceptions_whenBothReasonFieldsExceedMaxLength_shouldTruncateValue
{
    // -- Arrange --
    NSString *nsexceptionReason = [@"n" stringByPaddingToLength:20000
                                                     withString:@"n"
                                                startingAtIndex:0];
    NSString *errorReason = [@"e" stringByPaddingToLength:20000 withString:@"e" startingAtIndex:0];
    NSDictionary *mockReport = @{
        @"crash" : @ {
            @"threads" : @[ @{
                @"index" : @0,
                @"crashed" : @YES,
                @"current_thread" : @YES,
                @"backtrace" : @ { @"contents" : @[] }
            } ],
            @"error" : @ {
                @"type" : @"nsexception",
                @"reason" : errorReason,
                @"nsexception" :
                    @ { @"name" : @"NSInvalidArgumentException", @"reason" : nsexceptionReason }
            }
        },
        @"binary_images" : @[],
        @"system" : @ { @"application_stats" : @ { @"application_in_foreground" : @YES } }
    };

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqual(exception.value.length, SentryMaxCrashExceptionValueLength);
    XCTAssertTrue([nsexceptionReason hasPrefix:exception.value]);
    XCTAssertFalse([exception.value hasPrefix:@"e"]);
}

- (void)testConvertExceptions_whenDiagnosisMakesValueExceedMaxLength_shouldTruncateValue
{
    // -- Arrange --
    NSString *reason = @"short reason";
    NSString *diagnosis = [@"Application threw exception Other: " stringByPaddingToLength:20000
                                                                               withString:@"d"
                                                                          startingAtIndex:0];
    NSDictionary *mockReport = [self nsexceptionReportWithReason:reason diagnosis:diagnosis];

    // -- Act --
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:mockReport inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];

    // -- Assert --
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertEqual(exception.value.length, SentryMaxCrashExceptionValueLength);
    XCTAssertTrue([exception.value hasPrefix:reason]);
    XCTAssertTrue([exception.value containsString:@" >\n"]);
}

- (SentryException *)firstExceptionOfReport:(NSString *)path
{
    NSDictionary *report = [self getCrashReport:path];
    SentryCrashReportConverter *reportConverter =
        [[SentryCrashReportConverter alloc] initWithReport:report inAppLogic:self.inAppLogic];
    SentryEvent *event = [reportConverter convertReportToEvent];
    XCTAssertNotNil(event);
    SentryException *exception = event.exceptions.firstObject;
    XCTAssertNotNil(exception);
    XCTAssertNotNil(exception.mechanism);
    return exception;
}

@end
