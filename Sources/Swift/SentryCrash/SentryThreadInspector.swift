// swiftlint:disable missing_docs
internal import _SentryPrivate

@_spi(Private) @objc public class SentryThreadInspector: NSObject {
    private let internalHelper: SentryDefaultThreadInspector

    override convenience init() {
        self.init(options: SentryDependencyContainer.sharedInstance().startOptions)
    }

    init(options: Options?) {
        internalHelper = SentryDefaultThreadInspector(options: options)
        super.init()
    }

    @objc public func stacktraceForCurrentThreadAsyncUnsafe() -> SentryStacktrace? {
        internalHelper.stacktraceForCurrentThreadAsyncUnsafe()
    }

    @objc public func getCurrentThreadsWithStackTrace() -> [SentryThread] {
        internalHelper.getCurrentThreadsWithStackTrace()
    }

    /// Returns captured stacks with kernel thread IDs instead of enumeration indices.
    func getCurrentHangThreads() -> [SentryThread] {
        internalHelper.getCurrentThreadsWithStackTrace(usingStableIDs: true)
    }

    @objc public func getCurrentThreads() -> [SentryThread] {
        internalHelper.getCurrentThreads()
    }

    @objc public func getThreadName(_ thread: UInt) -> String? {
        internalHelper.getThreadName(thread)
    }
}
// swiftlint:enable missing_docs
