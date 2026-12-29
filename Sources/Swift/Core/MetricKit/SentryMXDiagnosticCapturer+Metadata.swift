#if os(iOS) || os(macOS) || os(visionOS)
import Foundation

/// Describes a MetricKit event with the app, OS and device metadata the diagnostic was recorded
/// with.
extension SentryMXDiagnosticCapturer {
    /// Whether the diagnostic was recorded by a previous process of the app instead of the running
    /// process.
    ///
    /// A diagnostic only counts as the current run's when that is certain. MetricKit reports the
    /// recording process on iOS 17 and macOS 14 and later. Without that, a diagnostic reported
    /// after the process started can only belong to this run. Everything else is
    /// treated as a previous process, so the running process's data is never attached by mistake.
    func isFromPreviousProcess(diagnostic: SentryMXDiagnostic) -> Bool {
        if let pid = diagnostic.metadata.pid {
            return pid != processIdentifier
        }
        return diagnostic.timestamp < processStartDate
    }

    /// Sets the release and the contexts of an event from a previous process.
    ///
    /// The client doesn't apply the scope to such events, so the event has to carry its contexts
    /// itself, reduced to the attributes known for the time the diagnostic was recorded. MetricKit
    /// can deliver a diagnostic after the app or the OS was updated, so the versions come from the
    /// diagnostic and not from the running app.
    func applyMetadata(of metadata: SentryMXDiagnostic.Metadata, to event: Event, runningScope: Scope) {
        applyRelease(appVersion: metadata.appVersion, appBuild: metadata.appBuild, to: event)

        let running = runningScope.contexts()
        var context = event.context ?? Contexts()
        let app = Self.diagnosticAppContext(for: metadata, runningApp: running.app)
        if !app.isEmpty {
            context.app = app
        }
        let os = Self.diagnosticOSContext(for: metadata, runningOS: running.os)
        if !os.isEmpty {
            context.os = os
        }
        let device = Self.diagnosticDeviceContext(for: metadata, runningDevice: running.device)
        if !device.isEmpty {
            context.device = device
        }
        // The runtime context says whether an iOS app runs on a Mac or through Mac Catalyst,
        // which can't change for the same app on the same device.
        if let runtime = running.runtime, !runtime.isEmpty {
            context.runtime = runtime
        }
        if !context.isEmpty {
            event.context = context
        }
    }

    /// Builds the app context from the attributes known for the time the diagnostic was recorded.
    /// Everything that depends on the running build or process, such as the app start time, is
    /// left out. The build type is only known for TestFlight builds, which MetricKit reports.
    static func diagnosticAppContext(for metadata: SentryMXDiagnostic.Metadata, runningApp: Contexts.App?) -> Contexts.App {
        var app = Contexts.App()
        // The bundle identifier doesn't change between builds, so the running one applies when
        // MetricKit doesn't report it.
        app.identifier = metadata.bundleIdentifier ?? runningApp?.identifier
        if !metadata.appVersion.isEmpty {
            app.version = metadata.appVersion
        }
        if !metadata.appBuild.isEmpty {
            app.build = metadata.appBuild
        }
        // MetricKit only tells whether the build was a TestFlight build, so the other build types
        // stay unknown. TestFlight builds use the same value as
        // `SentryDefaultScopeContextEnricher.buildType`.
        if metadata.isTestFlightApp == true {
            app.buildType = "test"
        }
        return app
    }

    /// Builds the OS context from the attributes known for the time the diagnostic was recorded.
    /// The running kernel version and jailbreak state describe today's device, so they are left
    /// out. When MetricKit doesn't report a parsable OS version, the version and build are left
    /// out as well instead of pairing the diagnostic with the running OS.
    static func diagnosticOSContext(for metadata: SentryMXDiagnostic.Metadata, runningOS: Contexts.OS?) -> Contexts.OS {
        var os = Contexts.OS()
        // The OS name doesn't change on a device, so the running one still applies.
        os.name = runningOS?.name
        if let osVersion = metadata.osVersion {
            os.version = osVersion
            os.build = metadata.osBuild
        }
        return os
    }

    /// Builds the device context from the device attributes that can't change between app runs on
    /// the same device, and the low power mode MetricKit reports for the time the diagnostic was
    /// recorded.
    static func diagnosticDeviceContext(for metadata: SentryMXDiagnostic.Metadata, runningDevice: Contexts.Device?) -> Contexts.Device {
        var device = diagnosticDeviceContext(runningDevice: runningDevice) ?? Contexts.Device()
        if let lowPowerModeEnabled = metadata.lowPowerModeEnabled {
            device.isLowPowerModeEnabled = lowPowerModeEnabled
        }
        return device
    }

    /// Keeps the device attributes that `SentryDefaultScopeContextEnricher.enrichScopeWithDeviceData`
    /// sets and that can't change between app runs on the same device.
    ///
    /// Everything the SDK samples while the app runs, such as free memory, the battery level or the
    /// low power mode, is left out.
    ///
    /// When adding a property to the enricher, copy it here when it can't change for the same device,
    /// and otherwise add its key to the mutable keys in
    /// `SentryMXManagerMetadataTests.testDiagnosticDeviceContext_whenScopeIsEnriched_shouldDropOnlyMutableKeys`,
    /// which fails for keys that aren't handled in either place.
    static func diagnosticDeviceContext(runningDevice: Contexts.Device?) -> Contexts.Device? {
        guard let runningDevice else {
            return nil
        }
        var device = Contexts.Device()
        device.architecture = runningDevice.architecture
        device.family = runningDevice.family
        device.model = runningDevice.model
        device.modelId = runningDevice.modelId
        device.isSimulator = runningDevice.isSimulator
        device.memorySize = runningDevice.memorySize
        device.screenHeightPixels = runningDevice.screenHeightPixels
        device.screenWidthPixels = runningDevice.screenWidthPixels
        device.isiOSAppOnMac = runningDevice.isiOSAppOnMac
        device.isMacCatalystApp = runningDevice.isMacCatalystApp
        device.isiOSAppOnVisionOS = runningDevice.isiOSAppOnVisionOS
        return device
    }

    private func applyRelease(appVersion: String, appBuild: String, to event: Event) {
        guard let recordedReleaseName = releaseResolver.releaseName(appVersion: appVersion, appBuild: appBuild) else {
            return
        }
        event.releaseName = recordedReleaseName
        event.dist = appBuild
    }
}

#endif
