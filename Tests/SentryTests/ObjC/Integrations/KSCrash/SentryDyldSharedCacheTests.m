#import <XCTest/XCTest.h>

#include "SentryDyldSharedCache.h"
#include "SentryKSCrashBinaryImageRevision.h"
#include <dlfcn.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <unistd.h>

typedef struct {
    struct mach_header_64 header;
    struct segment_command_64 text;
    struct uuid_command uuid;
} TestImage;

// Fill the table so these tests never ask the kernel about synthetic addresses.
static SentryDyldSharedCache
cacheForRange(const void *start, size_t length, bool executable)
{
    SentryDyldSharedCache cache = { .submapID = 1 };
    cache.count = sizeof(cache.ranges) / sizeof(cache.ranges[0]);
    cache.ranges[cache.count - 1] = (SentryDyldSharedCacheRange) {
        .start = (uintptr_t)start, .length = length, .executable = executable
    };
    return cache;
}

static TestImage
testImage(void)
{
    return (TestImage) {
        .header = { .magic = MH_MAGIC_64,
            .flags = MH_DYLIB_IN_CACHE,
            .ncmds = 2,
            .sizeofcmds = sizeof(struct segment_command_64) + sizeof(struct uuid_command) },
        .text = { .cmd = LC_SEGMENT_64,
            .cmdsize = sizeof(struct segment_command_64),
            .segname = SEG_TEXT,
            .vmaddr = 0x1000,
            .vmsize = 0x2000 },
        .uuid = { .cmd = LC_UUID, .cmdsize = sizeof(struct uuid_command), .uuid = { 42 } },
    };
}

@interface SentryDyldSharedCacheTests : XCTestCase
@end

@implementation SentryDyldSharedCacheTests

- (void)testName_whenTableIsFull_shouldRespectBothBoundsAndStillServeHits
{
    // -- Arrange --
    const char name[] = "_abc";
    SentryDyldSharedCache cache = cacheForRange(name + 1, 4, false);

    // -- Act & Assert --
    XCTAssertTrue(sentry_sharedCacheContainsName(&cache, name + 1, 4));
    XCTAssertFalse(sentry_sharedCacheContainsName(&cache, name + 1, 3));
    XCTAssertFalse(sentry_sharedCacheContainsName(&cache, name, sizeof(name)));
    XCTAssertFalse(sentry_sharedCacheContainsName(&cache, name + sizeof(name), 1));
    cache = cacheForRange(name, sizeof(name) - 1, false);
    XCTAssertFalse(sentry_sharedCacheContainsName(&cache, name, sizeof(name)));
}

- (void)testImage_whenCommandsEndAtRangeBoundary_shouldReadTextAndUUID
{
    // -- Arrange --
    TestImage input = testImage();
    SentryDyldSharedCache cache = cacheForRange(&input, sizeof(input), true);
    SentryDyldSharedImage image = { 0 };

    // -- Act --
    bool success = sentry_readSharedCacheImage(&cache, &input, &image);

    // -- Assert --
    XCTAssertTrue(success);
    XCTAssertEqual(image.vmAddress, input.text.vmaddr);
    XCTAssertEqual(image.size, input.text.vmsize);
    XCTAssertTrue(image.uuid == input.uuid.uuid);
}

- (void)testImage_whenNotFullyInsideExecutableCacheRange_shouldFallBack
{
    // -- Arrange --
    TestImage input = testImage();
    SentryDyldSharedCache cache = cacheForRange(&input, sizeof(input), false);
    SentryDyldSharedImage image = { 0 };

    // -- Act & Assert --
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    cache = cacheForRange(&input, sizeof(input.header) - 1, true);
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    cache = cacheForRange(&input, sizeof(input) - 1, true);
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    cache = cacheForRange(&input, sizeof(input), true);
    input.header.flags = 0;
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
}

- (void)testImage_whenCommandsAreMalformed_shouldFallBackWithoutPublishingPartialMetadata
{
    // -- Arrange --
    TestImage input = testImage();
    SentryDyldSharedCache cache = cacheForRange(&input, sizeof(input), true);
    SentryDyldSharedImage image = { 0 };

    // -- Act & Assert --
    input.uuid.cmdsize = UINT32_MAX;
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    input.uuid.cmdsize = 0;
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    input.uuid.cmdsize = sizeof(struct load_command);
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    input = testImage();
    input.header.ncmds++;
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    input.text.cmdsize--;
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    XCTAssertEqual(image.size, 0);
}

- (void)testInit_shouldRejectProcessMemoryAndResetDiscoveredRanges
{
    // -- Arrange --
    TestImage input = testImage();
    SentryDyldSharedCache cache = cacheForRange(&input, sizeof(input), true);
    SentryDyldSharedImage image = { 0 };

    // -- Act --
    sentry_initDyldSharedCache(&cache);

    // -- Assert --
    XCTAssertEqual(cache.count, 0);
    XCTAssertFalse(sentry_readSharedCacheImage(&cache, &input, &image));
    XCTAssertFalse(sentry_sharedCacheContainsName(&cache, "not in dyld", 4096));
#if TARGET_OS_SIMULATOR || !defined(__arm64__) || !defined(__LP64__)
    XCTAssertEqual(cache.submapID, 0);
#endif
}

#if defined(__arm64__) && defined(__LP64__) && !TARGET_OS_SIMULATOR
- (void)testImage_whenSystemLibraryIsInSharedCache_shouldMatchMachOTextSegment
{
    // -- Arrange --
    Dl_info info = { 0 };
    XCTAssertNotEqual(dladdr((const void *)&getpid, &info), 0);
    const struct mach_header_64 *header = info.dli_fbase;
    XCTSkipIf(header == NULL || !(header->flags & MH_DYLIB_IN_CACHE)
            || sentry_dyldSharedCacheBaseAddress() == 0,
        @"No system shared cache");
    unsigned long textSize = 0;
    XCTAssertNotEqual(getsegmentdata(header, SEG_TEXT, &textSize), NULL);
    SentryDyldSharedCache cache = { 0 };
    sentry_initDyldSharedCache(&cache);
    SentryDyldSharedImage image = { 0 };

    // -- Act --
    bool success = sentry_readSharedCacheImage(&cache, header, &image);

    // -- Assert --
    XCTAssertTrue(success);
    XCTAssertEqual(cache.count, 1);
    XCTAssertEqual(image.size, textSize);
}
#endif

@end
