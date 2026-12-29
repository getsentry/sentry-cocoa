// swiftlint:disable file_length missing_docs
internal import _SentryPrivate
import Darwin
import Foundation

@objc @_spi(Private) public protocol SentryScopeContextEnricher {
    func enrichScope(_ scope: Scope)
}

struct SentrySystemInfo {
    let systemName: String
    let osBuild: String
    let kernelVersion: String
    let isJailbroken: Bool
    let cpuArchitecture: String
    let machine: String?
    let model: String?
    let freeMemorySize: UInt64
    let usableMemorySize: UInt64
    let memorySize: UInt64
    let appStartTime: String
    let appID: String?
    let buildType: String
}

protocol SentrySystemInfoProvider: AnyObject {
    func systemInfo() -> SentrySystemInfo
}

final class SentryDefaultSystemInfoProvider: SentrySystemInfoProvider {
    private let memoryMetricsProvider: SentryMemoryMetricsProvider
    private let binaryImageCache: SentryBinaryImageCache
    private let bundle: Bundle
    private let appStartTime: String

    init(
        memoryMetricsProvider: SentryMemoryMetricsProvider,
        binaryImageCache: SentryBinaryImageCache,
        dateProvider: SentryCurrentDateProvider,
        bundle: Bundle = .main
    ) {
        self.memoryMetricsProvider = memoryMetricsProvider
        self.binaryImageCache = binaryImageCache
        self.bundle = bundle
        self.appStartTime = Self.iso8601DateString(dateProvider.date())
    }

    func systemInfo() -> SentrySystemInfo {
        let images = binaryImageCache.getAllBinaryImages()
        return SentrySystemInfo(
            systemName: Self.systemName,
            osBuild: Self.sysctlString("kern.osversion"),
            kernelVersion: Self.sysctlString("kern.version"),
            isJailbroken: images.contains { $0.name.contains("MobileSubstrate") },
            cpuArchitecture: Self.cpuArchitecture,
            machine: Self.machine,
            model: Self.model,
            freeMemorySize: memoryMetricsProvider.freeMemorySize,
            usableMemorySize: memoryMetricsProvider.usableMemorySize,
            memorySize: memoryMetricsProvider.totalMemorySize,
            appStartTime: appStartTime,
            appID: appID(from: images),
            buildType: Self.buildType
        )
    }

    private func appID(from images: [SentryBinaryImageInfo]) -> String? {
        guard let executablePath = bundle.executablePath else {
            return nil
        }
        if let exactImage = images.first(where: { $0.name == executablePath }) {
            return exactImage.uuid
        }
        let executableName = URL(fileURLWithPath: executablePath).lastPathComponent
        return images.first { $0.name.contains(executableName) }?.uuid
    }

    private static var systemName: String {
#if os(macOS) || targetEnvironment(macCatalyst)
        return "macOS"
#elseif os(iOS)
        return "iOS"
#elseif os(tvOS)
        return "tvOS"
#elseif os(watchOS)
        return "watchOS"
#elseif os(visionOS)
        return "visionOS"
#endif
    }

    private static var machine: String? {
#if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
#elseif os(macOS)
        return sysctlString("hw.model")
#else
        return sysctlString("hw.machine")
#endif
    }

    private static var model: String? {
#if targetEnvironment(simulator)
        return "simulator"
#elseif os(macOS)
        return nil
#else
        return sysctlString("hw.model")
#endif
    }

    private static var cpuArchitecture: String {
        var cpuType: cpu_type_t = 0
        var cpuTypeSize = MemoryLayout<cpu_type_t>.size
        if sysctlbyname("hw.cputype", &cpuType, &cpuTypeSize, nil, 0) == 0 {
            switch cpuType {
            case CPU_TYPE_ARM64, CPU_TYPE_ARM64_32:
                return "arm64"
            case CPU_TYPE_ARM:
                var cpuSubtype: cpu_subtype_t = 0
                var cpuSubtypeSize = MemoryLayout<cpu_subtype_t>.size
                if sysctlbyname("hw.cpusubtype", &cpuSubtype, &cpuSubtypeSize, nil, 0) == 0 {
                    switch cpuSubtype {
                    case CPU_SUBTYPE_ARM_V6:
                        return "armv6"
                    case CPU_SUBTYPE_ARM_V7:
                        return "armv7"
                    case CPU_SUBTYPE_ARM_V7F:
                        return "armv7f"
                    case CPU_SUBTYPE_ARM_V7K:
                        return "armv7k"
                    case CPU_SUBTYPE_ARM_V7S:
                        return "armv7s"
                    default:
                        break
                    }
                }
                return "arm"
            case CPU_TYPE_X86_64:
                return "x86_64"
            case CPU_TYPE_X86:
                return "x86"
            default:
                break
            }
        }
#if arch(arm64) || arch(arm64_32)
        return "arm64"
#elseif arch(arm)
        return "arm"
#elseif arch(x86_64)
        return "x86_64"
#elseif arch(i386)
        return "x86"
#endif
    }

    private static var buildType: String {
#if targetEnvironment(simulator)
        return "simulator"
#elseif DEBUG
        return "debug"
#else
        let parser = SentryMobileProvisionParser()
        if parser.hasEmbeddedMobileProvisionProfile() {
            if parser.mobileProvisionProfileAllowsDebugging {
                return "debug"
            }
            return parser.mobileProvisionProfileProvisionsAllDevices ? "enterprise" : "adhoc"
        }
#if os(iOS)
        let receiptURL = Bundle.main.appStoreReceiptURL
        if receiptURL?.lastPathComponent == "sandboxReceipt" {
            return "test"
        }
        if receiptURL?.lastPathComponent == "receipt",
           let receiptURL,
           FileManager.default.fileExists(atPath: receiptURL.path) {
            return "app store"
        }
#endif
        return "unknown"
#endif
    }

    private static func iso8601DateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter.string(from: date)
    }

    private static func sysctlString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            return ""
        }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else {
            return ""
        }
        return String(cString: value)
    }
}

final class SentryDefaultScopeContextEnricher: NSObject, SentryScopeContextEnricher {
    typealias OSVersionProvider = () -> String
    typealias ScreenSizeProvider = () -> CGSize

    private let processInfoWrapper: SentryProcessInfoSource
    private let systemInfoProvider: SentrySystemInfoProvider
    private let bundleInfo: [String: Any]
    private let osVersionProvider: OSVersionProvider
    private let screenSizeProvider: ScreenSizeProvider

    init(
        processInfoWrapper: SentryProcessInfoSource,
        systemInfoProvider: SentrySystemInfoProvider,
        bundleInfo: [String: Any] = Bundle.main.infoDictionary ?? [:],
        osVersionProvider: @escaping OSVersionProvider,
        screenSizeProvider: @escaping ScreenSizeProvider = { .zero }
    ) {
        self.processInfoWrapper = processInfoWrapper
        self.systemInfoProvider = systemInfoProvider
        self.bundleInfo = bundleInfo
        self.osVersionProvider = osVersionProvider
        self.screenSizeProvider = screenSizeProvider
    }

    func enrichScope(_ scope: Scope) {
        let systemInfo = systemInfoProvider.systemInfo()
        enrichScopeWithOSData(scope, systemInfo: systemInfo)
        enrichScopeWithDeviceData(scope, systemInfo: systemInfo)
        enrichScopeWithAppData(scope, systemInfo: systemInfo)
        enrichScopeWithRuntimeData(scope)
    }

    private func enrichScopeWithOSData(_ scope: Scope, systemInfo: SentrySystemInfo) {
        var os = Contexts.OS()
        os.name = systemInfo.systemName
        os.version = osVersionProvider()
        os.build = systemInfo.osBuild
        os.kernelVersion = systemInfo.kernelVersion
        os.isRooted = systemInfo.isJailbroken
        scope.setContext(os, name: .os)
    }

    private func enrichScopeWithDeviceData(_ scope: Scope, systemInfo: SentrySystemInfo) {
        var device = Contexts.Device()
        device.isSimulator = Self.isSimulator
        device.family = Self.deviceFamily(from: systemInfo.systemName)
        device.architecture = systemInfo.cpuArchitecture
        device.freeMemory = systemInfo.freeMemorySize
        device.usableMemory = systemInfo.usableMemorySize
        device.memorySize = systemInfo.memorySize
        device.model = systemInfo.machine
        device.modelId = systemInfo.model

        if processInfoWrapper.isiOSAppOnMac {
            device.isiOSAppOnMac = true
        }
        if processInfoWrapper.isMacCatalystApp {
            device.isMacCatalystApp = true
        }
        if processInfoWrapper.isiOSAppOnVisionOS {
            device.isiOSAppOnVisionOS = true
        }

        let screenSize = screenSizeProvider()
        if screenSize != .zero {
            device.screenHeightPixels = Int(screenSize.height)
            device.screenWidthPixels = Int(screenSize.width)
        }

        scope.setContext(device, name: .device)
    }

    private func enrichScopeWithAppData(_ scope: Scope, systemInfo: SentrySystemInfo) {
        var app = Contexts.App()
        app.startTime = systemInfo.appStartTime
        app.buildType = systemInfo.buildType
        app.identifier = bundleInfo["CFBundleIdentifier"] as? String
        app.name = bundleInfo["CFBundleName"] as? String
        app.build = bundleInfo["CFBundleVersion"] as? String
        app.version = bundleInfo["CFBundleShortVersionString"] as? String
        app.id = systemInfo.appID
        scope.setContext(app, name: .app)
    }

    private func enrichScopeWithRuntimeData(_ scope: Scope) {
        var runtime = Contexts.Runtime()
        if processInfoWrapper.isiOSAppOnMac {
            runtime.name = "iOS App on Mac"
            runtime.rawDescription = "ios-app-on-mac"
        }
        if processInfoWrapper.isMacCatalystApp {
            runtime.name = "Mac Catalyst App"
            runtime.rawDescription = "mac-catalyst-app"
        }
        if !runtime.isEmpty {
            scope.setContext(runtime, name: .runtime)
        }
    }

    private static var isSimulator: Bool {
#if targetEnvironment(simulator)
        return true
#else
        return false
#endif
    }

    private static func deviceFamily(from systemName: String) -> String {
#if targetEnvironment(macCatalyst)
        return "macOS"
#else
        return systemName.components(separatedBy: .whitespacesAndNewlines).first ?? systemName
#endif
    }
}
// swiftlint:enable file_length missing_docs
