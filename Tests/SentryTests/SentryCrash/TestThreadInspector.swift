#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import Foundation
import SentryTestUtils

class TestDefaultThreadInspector: SentryDefaultThreadInspector {

    var allThreads: [SentryThread]?
    var getCurrentThreadsInvocations = 0
    var getCurrentThreadsWithStackTraceInvocations = 0
    let stacktraceForCurrentThreadInvocations = Invocations<Void>()

    static var instance: TestDefaultThreadInspector {
        // We need something to pass to the super initializer, because the empty initializer has been marked unavailable.
        let inAppLogic = SentryInAppLogic(inAppIncludes: [])
        let crashStackEntryMapper = SentryCrashStackEntryMapper(inAppLogic: inAppLogic)
        let stacktraceBuilder = SentryStacktraceBuilder(crashStackEntryMapper: crashStackEntryMapper)
        return TestDefaultThreadInspector(stacktraceBuilder: stacktraceBuilder, andMachineContextWrapper: SentryCrashDefaultMachineContextWrapper())
    }

    override func stacktraceForCurrentThreadAsyncUnsafe() -> SentryStacktrace? {
        stacktraceForCurrentThreadInvocations.record(Void())
        return allThreads?.first?.stacktrace ?? TestData.thread.stacktrace
    }

    override func getCurrentThreads() -> [SentryThread] {
        getCurrentThreadsInvocations += 1
        return allThreads ?? [TestData.thread]
    }

    override func getCurrentThreadsWithStackTrace() -> [SentryThread] {
        getCurrentThreadsWithStackTraceInvocations += 1
        return allThreads ?? [TestData.thread]
    }

}

class TestThreadInspector: SentryThreadInspector {

    var allThreads: [SentryThread]?
    let stacktraceForCurrentThreadInvocations = Invocations<Void>()

    static var instance: TestThreadInspector {
        return TestThreadInspector(options: SentryDependencyContainer.sharedInstance().startOptions)
    }

    override func stacktraceForCurrentThreadAsyncUnsafe() -> SentryStacktrace? {
        stacktraceForCurrentThreadInvocations.record(Void())
        return allThreads?.first?.stacktrace ?? TestData.thread.stacktrace
    }

    override func getCurrentThreadsWithStackTrace() -> [SentryThread] {
        return allThreads ?? [TestData.thread]
    }

    override func getCurrentHangThreads() -> [SentryThread] {
        getCurrentThreadsWithStackTrace()
    }

}
