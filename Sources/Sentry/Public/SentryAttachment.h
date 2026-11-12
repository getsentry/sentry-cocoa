// SentryAttachment is implemented in Swift (`Attachment`).
// This header stays so existing `#import <Sentry/SentryAttachment.h>` and
// `#import <SentryWithoutUIKit/SentryAttachment.h>` keep compiling.
// It declares no interface, because declaring the class here would duplicate
// the Swift type. Use `@import Sentry;` to get the class declaration.
