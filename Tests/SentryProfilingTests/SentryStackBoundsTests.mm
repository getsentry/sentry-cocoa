#import "SentryStackBounds.hpp"
#import <XCTest/XCTest.h>

using sentry::profiling::StackBounds;
using sentry::profiling::StackFrame;

@interface SentryStackBoundsTests : XCTestCase
@end

@implementation SentryStackBoundsTests

- (void)testContains_whenFrameTouchesEitherBoundary_shouldExcludeFrame
{
    // -- Arrange --
    const StackBounds bounds { 0x200, 0x100 };
    const std::uintptr_t upperLimit = bounds.start - sizeof(StackFrame);

    // -- Act & Assert --
    XCTAssertTrue(bounds.isValid());
    XCTAssertFalse(bounds.contains(bounds.end));
    XCTAssertTrue(bounds.contains(bounds.end + 1));
    XCTAssertTrue(bounds.contains(upperLimit - 1));
    XCTAssertFalse(bounds.contains(upperLimit));
}

- (void)testIsAligned_whenAddressMatchesArchitectureAlignment_shouldReturnTrue
{
    // -- Act & Assert --
#if CPU(ARM) && !CPU(ARM64)
    XCTAssertFalse(StackFrame::isAligned(std::uintptr_t { 0x100 }));
    XCTAssertTrue(StackFrame::isAligned(std::uintptr_t { 0x108 }));
#else
    XCTAssertTrue(StackFrame::isAligned(std::uintptr_t { 0x100 }));
    XCTAssertFalse(StackFrame::isAligned(std::uintptr_t { 0x108 }));
#endif
}

@end
