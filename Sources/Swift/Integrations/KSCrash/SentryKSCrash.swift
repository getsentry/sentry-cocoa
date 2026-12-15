/// All types related to KSCrash should live under this type
@_spi(Private) public enum SentryKSCrash {
    /// Creates an installer for the current SDK lifecycle.
    protocol InstallerProvider {
        /// The installer used to set up KSCrash crash reporting.
        associatedtype Installing: SentryKSCrash.Installing

        func makeKSCrashInstaller(configuration: Installer.Configuration) -> Installing
    }
}
