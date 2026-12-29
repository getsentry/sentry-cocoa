// swiftlint:disable missing_docs
internal import _SentryPrivate

@_spi(Private) @objc public final class SentryExtraContextProvider: NSObject {
    
    private static let kSentryProcessInfoThermalStateNominal = "nominal"
    private static let kSentryProcessInfoThermalStateFair = "fair"
    private static let kSentryProcessInfoThermalStateSerious = "serious"
    private static let kSentryProcessInfoThermalStateCritical = "critical"
    
    private let memoryMetricsProvider: SentryMemoryMetricsProvider
    private let processInfoWrapper: SentryProcessInfoSource
    private let reachability: SentryReachability
    
    #if (os(iOS)) && !SENTRY_NO_UI_FRAMEWORK
    private let deviceWrapper: SentryUIDeviceWrapper
    #if !targetEnvironment(macCatalyst)
    private let hingeObserver: SentryHingeObserving

    init(memoryMetricsProvider: SentryMemoryMetricsProvider, processInfoWrapper: SentryProcessInfoSource, deviceWrapper: SentryUIDeviceWrapper, hingeObserver: SentryHingeObserving, reachability: SentryReachability) {
        self.memoryMetricsProvider = memoryMetricsProvider
        self.processInfoWrapper = processInfoWrapper
        self.deviceWrapper = deviceWrapper
        self.hingeObserver = hingeObserver
        self.reachability = reachability
    }
    #else
    init(memoryMetricsProvider: SentryMemoryMetricsProvider, processInfoWrapper: SentryProcessInfoSource, deviceWrapper: SentryUIDeviceWrapper, reachability: SentryReachability) {
        self.memoryMetricsProvider = memoryMetricsProvider
        self.processInfoWrapper = processInfoWrapper
        self.deviceWrapper = deviceWrapper
        self.reachability = reachability
    }
    #endif // !targetEnvironment(macCatalyst)
    #else
    init(memoryMetricsProvider: SentryMemoryMetricsProvider, processInfoWrapper: SentryProcessInfoSource, reachability: SentryReachability) {
        self.memoryMetricsProvider = memoryMetricsProvider
        self.processInfoWrapper = processInfoWrapper
        self.reachability = reachability
    }
    #endif
    
    @objc public func getExtraContext() -> [String: Any] {
        var contexts = Contexts()
        applyExtraContext(to: &contexts)
        return contexts.dictionary
    }

    /// Updates the device and app contexts with the values that change while the app runs.
    func applyExtraContext(to contexts: inout Contexts) {
        var device = contexts.device ?? Contexts.Device()
        applyExtraDeviceContext(to: &device)
        contexts.device = device

        var app = contexts.app ?? Contexts.App()
        app.memory = memoryMetricsProvider.appMemorySize
        contexts.app = app
    }

    private func applyExtraDeviceContext(to device: inout Contexts.Device) {
        device.freeMemory = memoryMetricsProvider.freeMemorySize
        device.processorCount = processInfoWrapper.processorCount

        let thermalState = processInfoWrapper.thermalState
        switch thermalState {
        case .nominal:
            device.thermalState = Self.kSentryProcessInfoThermalStateNominal
        case .fair:
            device.thermalState = Self.kSentryProcessInfoThermalStateFair
        case .serious:
            device.thermalState = Self.kSentryProcessInfoThermalStateSerious
        case .critical:
            device.thermalState = Self.kSentryProcessInfoThermalStateCritical
        default:
            SentrySDKLog.warning("Unexpected thermal state enum value: \(thermalState)")
        }

        device.isLowPowerModeEnabled = processInfoWrapper.isLowPowerModeEnabled

        // The connection type is only known while the SDK monitors connectivity, which it does as
        // long as it has a transport. `connection_type` is the device context alias of
        // `network.connection.type`, so `connection_effective_type` mirrors
        // `network.connection.effective_type` the same way.
        // https://conventions.sentry.dev/attributes/network/
        if let connection = reachability.currentConnection {
            device.connectionType = connection.type
            if let effectiveType = connection.effectiveType {
                device.connectionEffectiveType = effectiveType
            }
        }
        
        #if (os(iOS)) && !SENTRY_NO_UI_FRAMEWORK
        if deviceWrapper.orientation != .unknown {
            device.orientation = deviceWrapper.orientation.isPortrait ? "portrait" : "landscape"
        }

        if deviceWrapper.isBatteryMonitoringEnabled {
            device.isCharging = deviceWrapper.batteryState == .charging
            device.batteryLevel = Double(Int(deviceWrapper.batteryLevel * 100))
        }

        #if !targetEnvironment(macCatalyst)
        // The hinge of foldable devices, such as iPhone Duo, is only known once UIKit reported it,
        // which requires iOS 27.1 and a device with a hinge. The value mirrors the status of the
        // hinge breadcrumbs: closed, partially_open, or fully_open.
        if let hingeState = hingeObserver.currentState, hingeState.status != .unknown {
            device.hingeStatus = hingeState.status.breadcrumbValue
        }
        #endif // !targetEnvironment(macCatalyst)
        #endif
    }
}
// swiftlint:enable missing_docs
