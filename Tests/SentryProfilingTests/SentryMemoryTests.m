@import SentryProfiling;
#import <XCTest/XCTest.h>
#include <limits.h>
#include <sys/mman.h>
#include <unistd.h>

@interface SentryMemoryTests : XCTestCase
@end

@implementation SentryMemoryTests

- (void)testMemoryIsReadable_whenRangeCrossesIntoProtectedPage_shouldReturnFalse
{
    // -- Arrange --
    const size_t pageSize = (size_t)getpagesize();
    unsigned char *pages
        = mmap(NULL, 2 * pageSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (pages == MAP_FAILED) {
        XCTFail(@"Could not allocate test pages");
        return;
    }
    if (mprotect(pages + pageSize, pageSize, PROT_NONE) != 0) {
        munmap(pages, 2 * pageSize);
        XCTFail(@"Could not protect the second page");
        return;
    }

    // -- Act & Assert --
    XCTAssertTrue(sentryMemoryIsReadable(pages + pageSize - 1, 1));
    XCTAssertFalse(sentryMemoryIsReadable(pages + pageSize - 1, 2));
    XCTAssertEqual(munmap(pages, 2 * pageSize), 0);
}

- (void)testMemoryIsReadable_whenByteCountExceedsIntMax_shouldReturnFalse
{
    // -- Arrange --
    int value = 0;

    // -- Act & Assert --
    XCTAssertFalse(sentryMemoryIsReadable(&value, (size_t)INT_MAX + 1));
}

@end
