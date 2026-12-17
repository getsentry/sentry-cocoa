import SentrySampleShared
import SentrySampleUITestShared
import XCTest

class BaseUITest: XCTestCase {
    internal lazy var app: XCUIApplication = newAppSession()

    // swiftlint:disable implicit_getter
    var automaticallyLaunchAndTerminateApp: Bool { get { true } }
    // swiftlint:enable implicit_getter
    var capturesSentryEnvelopes: Bool { false }
    private var envelopeReceiver: LocalEnvelopeReceiver?

    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        guard capturesSentryEnvelopes else { return }

        let receiver = try LocalEnvelopeReceiver()
        envelopeReceiver = receiver
        let port = try await receiver.start()
        app.launchEnvironment[SentrySDKOverrides.Special.dsn.rawValue] = "http://public@127.0.0.1:\(port)/1"
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        // The exact `ui-tests` environment disables HTTP transport in Debug builds.
        app.launchEnvironment[SentrySDKOverrides.Scope.environment.rawValue] = capturesSentryEnvelopes ? "ui-tests-local" : "ui-tests"
        app.launchArguments.append(SentrySDKOverrides.Special.wipeDataOnLaunch.rawValue)
        if capturesSentryEnvelopes {
            app.launchArguments.append(SentrySDKOverrides.WatchdogTerminations.disableTracking.rawValue)
        }
        if automaticallyLaunchAndTerminateApp {
            launchApp(activateBeforeLaunch: !capturesSentryEnvelopes)
        }
    }

    override func tearDown() {
        if automaticallyLaunchAndTerminateApp || capturesSentryEnvelopes {
            app.terminate()
        }
        super.tearDown()
    }

    @MainActor
    override func tearDown() async throws {
        await envelopeReceiver?.stop()
        envelopeReceiver = nil
        try await super.tearDown()
    }
}

extension BaseUITest {
    @MainActor
    func awaitEvent(timeout: TimeInterval, where matches: @escaping @Sendable (LocalEnvelopeReceiver.Event) -> Bool) async throws -> LocalEnvelopeReceiver.Event {
        let receiver = try XCTUnwrap(envelopeReceiver, "Enable capturesSentryEnvelopes to receive events")
        return try await receiver.awaitEvent(timeout: timeout, where: matches)
    }

    @MainActor
    func receivedSessions() async throws -> [LocalEnvelopeReceiver.Session] {
        let receiver = try XCTUnwrap(envelopeReceiver, "Enable capturesSentryEnvelopes to receive sessions")
        return await receiver.sessions
    }

    func newAppSession() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["--io.sentry.ui-test.test-name"] = name
        app.launchArguments.append(SentrySDKOverrides.Spotlight.disable.rawValue)
        return app
    }
    
    func launchApp(args: [String] = [], env: [String: String] = [:], activateBeforeLaunch: Bool = true) {
        app.launchArguments.append(contentsOf: args)
        for (k, v) in env {
            app.launchEnvironment[k] = v
        }

        // Calling activate() and then launch() effectively launches the app twice, interfering with
        // local debugging. Only call activate if there isn't a debugger attached, which is a decent
        // proxy for whether this is running in CI.
        if !isDebugging() && activateBeforeLaunch {
            // activate() appears to drop launch args and environment variables, so save them beforehand and reset them before subsequent calls to launch()
            let launchArguments = app.launchArguments
            let launchEnvironment = app.launchEnvironment

            // App prewarming can sometimes cause simulators to get stuck in UI tests, activating them
            // before launching clears any prewarming state.
            app.activate()

            app.launchArguments = launchArguments
            app.launchEnvironment = launchEnvironment
        }

        app.launch()

        waitForExistenceOfMainScreen()
    }
    
    func waitForExistenceOfMainScreen() {
        app.waitForExistence("Home Screen doesn't exist.")
    }
}
