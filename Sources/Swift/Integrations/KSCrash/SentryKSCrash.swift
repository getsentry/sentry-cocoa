/// All types related to KSCrash should live under this type
@_spi(Private) public enum SentryKSCrash {
    /// Provides the crash backend's handler for fatal NSExceptions.
    protocol FatalExceptionHandlerProvider {
        /// `nil` when the crash handler isn't installed for the current SDK lifecycle.
        var fatalExceptionHandler: (@convention(c) (NSException) -> Void)? { get }
    }

    /// Creates an installer for the current SDK lifecycle.
    protocol InstallerProvider {
        /// The installer used to set up KSCrash crash reporting.
        associatedtype Installing: SentryKSCrash.Installing

        func makeKSCrashInstaller(configuration: Installer.Configuration) -> Installing
    }
}
