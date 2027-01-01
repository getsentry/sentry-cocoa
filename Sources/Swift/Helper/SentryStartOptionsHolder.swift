/// Holds the options passed to `SentrySDK.start`.
///
/// These are the options of the SDK started through `SentrySDK.start`, not of every client. A
/// `SentryClient` created by hand and bound to its own `SentryHub` keeps its own options, so code
/// that has a hub or a client must read the options from there.
///
/// The holder has a lock of its own that it never holds while calling other code. Reading the
/// options therefore can't deadlock with, or wait for, the locks of the dependency container or
/// of the current hub.
final class SentryStartOptionsHolder {
    private let storage = SentryMutex<Options?>(nil)

    var options: Options? {
        get { storage.withLock { $0 } }
        set {
            // Release the previous options after unlocking, so that their deinit doesn't run
            // inside the critical section.
            let previous = storage.withLock { current -> Options? in
                let previous = current
                current = newValue
                return previous
            }
            withExtendedLifetime(previous) {}
        }
    }
}
