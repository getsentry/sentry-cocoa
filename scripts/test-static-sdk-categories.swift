import Foundation
import MachO
import Sentry

private var missing: [String] = []
private var checkCount = 0

private func isLinked(_ method: Method?) -> Bool {
    // An inherited system implementation (e.g. NSObject.description) doesn't count.
    guard let method else { return false }
    var image = Dl_info()
    let address = unsafeBitCast(method_getImplementation(method), to: UnsafeRawPointer.self)
    return dladdr(address, &image) != 0 && image.dli_fbase == #dsohandle
}

// Use runtime names throughout. Referencing an SDK type directly can pull in the
// very category we're checking and hide a linker regression.
private func check(_ className: String, methods: [String] = [], classMethods: [String] = [], protocols: [String] = []) {
    guard let type = NSClassFromString(className) else {
        missing.append("class \(className)")
        return
    }
    checkCount += methods.count + classMethods.count + protocols.count
    for name in methods where !isLinked(class_getInstanceMethod(type, NSSelectorFromString(name))) {
        missing.append("-[\(className) \(name)]")
    }
    for name in classMethods where !isLinked(class_getClassMethod(type, NSSelectorFromString(name))) {
        missing.append("+[\(className) \(name)]")
    }
    for name in protocols {
        if let proto = NSProtocolFromString(name), class_conformsToProtocol(type, proto) { continue }
        missing.append("\(className) conformance to \(name)")
    }
}

// Private Swift classes have a compiler-generated discriminator before the class name.
private func privateClassName(_ name: String) -> String {
    var count: UInt32 = 0
    guard let names = objc_copyClassNamesForImage(_dyld_get_image_name(0), &count) else { return name }
    defer { free(names) }
    return UnsafeBufferPointer(start: names, count: Int(count))
        .lazy.map { String(cString: $0) }.first { $0.hasSuffix(name) } ?? name
}

print("SDK enabled:", SentrySDK.isEnabled)

check("NSData", methods: ["asInputStream", "streamSize"])
check("NSURL", methods: ["asInputStream", "streamSize"])
check("NSNotificationCenter", protocols: ["Sentry.SentryNSNotificationCenterWrapper"])
check("NSProcessInfo", methods: ["processDirectoryPath", "processPath", "isiOSAppOnVisionOS"],
      protocols: ["Sentry.SentryProcessInfoSource"])

for capture in ["captureMessage:", "captureException:", "captureError:"] {
    check("SentryClientInternal", methods: [
        capture, capture + "withScope:", capture + "withScope:hint:", capture + "withScope:attachAllThreads:"
    ])
}
for send in [
    "sendEvent:withScope:alwaysAttachStacktrace:",
    "sendEvent:withScope:alwaysAttachStacktrace:isFatalEvent:",
    "sendEvent:withScope:alwaysAttachStacktrace:isFatalEvent:additionalEnvelopeItems:",
    "sendEvent:withSession:withScope:"
] {
    check("SentryClientInternal", methods: [send, send + "hint:"])
}
check("SentryClientInternal", methods: [
    // Attachments
    "populateHintAttachments:scope:isFromPreviousProcess:", "addAttachmentProcessor:",
    "removeAttachmentProcessor:", "processAttachmentsForEvent:attachments:",
    // EventCapture and ErrorEvents
    "captureEvent:", "captureEvent:withScope:", "captureEvent:withScope:additionalEnvelopeItems:", "captureEvent:withScope:hint:",
    "buildExceptionEvent:", "buildErrorEvent:", "exceptionForError:",
    // EventContext
    "setSdk:", "setUserIdIfNoUserSet:", "isWatchdogTermination:isFatalEvent:", "applyCultureContextToEvent:",
    "applyExtraDeviceContextToEvent:", "removeExtraDeviceContextFromEvent:", "modifyContext:key:block:",
    // EventPreparation
    "prepareEvent:withScope:alwaysAttachStacktrace:", "prepareEvent:withScope:alwaysAttachStacktrace:isFatalEvent:",
    "prepareEvent:withScope:alwaysAttachStacktrace:isFatalEvent:hint:",
    "prepareEvent:withScope:alwaysAttachStacktrace:isFatalEvent:currentScope:",
    "recordPartiallyDroppedSpans:withReason:withCurrentSpanCount:", "isSampled:", "callEventProcessors:",
    "recordLost:reason:", "recordLostSpanWithReason:quantity:",
    // ReplayAndFeedback
    "isValidFeedbackEvent:", "captureReplayEvent:replayRecording:video:withScope:",
    "captureSerializedFeedback:withEventId:attachments:scope:", "captureSerializedFeedback:withEventId:attachments:scope:currentScope:",
    // SessionsAndCrashes
    "captureFatalEvent:withScope:", "captureFatalEvent:withSession:withScope:", "saveCrashTransaction:withScope:",
    "captureEventIncrementingSessionErrorCount:withScope:", "captureEventIncrementingSessionErrorCount:withScope:hint:",
    "captureEventIncrementingSessionErrorCount:withScope:alwaysAttachStacktrace:hint:", "captureSession:",
    // Telemetry
    "_swiftCaptureLog:withScope:", "_swiftCaptureLog:withScope:currentScope:", "recordDroppedLogInClientReport:",
    "recordDroppedTraceMetricInClientReport:", "recordDroppedItemInClientReportWithItemCategory:byteCategory:byteCountBlock:",
    "getTelemetryProcessor"
])

for model in ["SentryBreadcrumb", "SentryDebugImage", "SentryEvent", "SentryException", "SentryMechanism",
              "SentryMessage", "SentryRequest", "SentryStacktrace", "SentryThread", "SentryUser"] {
    check(model, protocols: ["SentryInternalSerializable"])
}
check("SentryMessage", methods: ["description"])
check("SentryStacktrace", classMethods: ["decodeFrom:"])
check("SentryOptions", methods: ["dataCollectionObjC", "initWithDictionary:didFailWithError:"])
check("SentryScope", methods: [
    "applyToSession:", "applyToEvent:maxBreadcrumb:", "overlayOnEvent:maxBreadcrumb:", "serialize",
    "addScopeObserver:", "setPropagationContextWithTraceId:spanId:", "addFeatureFlagWithName:result:", "clearFeatureFlags",
    "configureUserPersistence:", "restorePersistedUser:", "attachments", "crashReportAttachments", "addCrashReportAttachmentInPath:",
    "breadcrumbs", "extras", "context", "fingerprints", "getContextForKey:", "performWithBreadcrumbsLocked:"
])
check("SentryTransactionContext", methods: [
    "initWithName:operation:", "initWithName:operation:sampled:sampleRate:sampleRand:",
    "initWithName:operation:traceId:spanId:parentSpanId:parentSampled:parentSampleRate:parentSampleRand:",
    "initWithName:nameSource:operation:origin:", "initWithName:nameSource:operation:origin:traceId:",
    "initWithName:nameSource:operation:origin:traceId:spanId:parentSpanId:parentSampled:parentSampleRate:parentSampleRand:",
    "initWithName:nameSource:operation:origin:traceId:spanId:parentSpanId:sampled:parentSampled:sampleRate:parentSampleRate:sampleRand:parentSampleRand:"
])
check(privateClassName("UnavailableSpan"), protocols: ["SentrySpan"])
check("Sentry.SentryFeedback", methods: ["serialize", "dataDictionary", "attachmentsForEnvelope"])
check("Sentry.SentryFileManager", protocols: ["Sentry.SentryFileManagerProtocol"])
check("Sentry.SentryBreadcrumbTracker", methods: ["connectivityChanged:typeDescription:"], protocols: ["Sentry.SentryReachabilityObserver"])
check("Sentry.SentryReplayNetworkDetails", methods: [
    "setRequestWithSize:bodyData:contentType:allHeaders:configuredHeaders:",
    "setResponseWithStatusCode:size:bodyData:contentType:allHeaders:configuredHeaders:", "serialize"
])

check("KSCrash", methods: [
    "captureBacktraceFromMachThread:addresses:count:", "captureBacktraceFromThread:addresses:count:",
    "captureBacktraceFromMachThread:addresses:count:isTruncated:", "captureBacktraceFromThread:addresses:count:isTruncated:",
    "symbolicateAddress:result:", "quickSymbolicateAddress:result:", "addHangObserver:",
    "setUserInfoString:forKey:", "setUserInfoInteger:forKey:", "setUserInfoUnsignedInteger:forKey:", "setUserInfoDouble:forKey:",
    "setUserInfoBool:forKey:", "setUserInfoDate:forKey:", "removeUserInfoValueForKey:"
], classMethods: ["namespaceIdentifier", "documentsURL", "applicationSupportURL", "cachesURL"])

#if os(macOS) || os(iOS)
check("SentryEvent", methods: ["isMetricKitEvent"])
check("Sentry.SentryMXManager", methods: ["didReceiveMetricPayloads:", "didReceiveDiagnosticPayloads:"], protocols: ["MXMetricManagerSubscriber"])
#endif

#if os(macOS)
check("NSApplication", methods: ["mainThread_isActive"], protocols: ["Sentry.SentryApplication"])
#elseif os(iOS)
check("UIApplication", methods: [
    "getKeyWindow", "getWindows", "getActiveWindowSize", "relevantViewControllersNames", "unsafeApplicationState", "mainThread_isActive"
], protocols: ["Sentry.SentryApplication", "Sentry.SentryUIApplication"])
check("SentryClientInternal", methods: ["applyCurrentViewNamesToEventContext:withScope:"])
check("Sentry.SentrySystemEventBreadcrumbs", methods: ["systemClockDidChangeTriggered:"])
check("Sentry.SentryUserFeedbackConfiguration", methods: [
    "applyConfigurationBuilders", "configurationForPresentationWithConfigure:", "copyForPresentation", "resetGlobalOnlyOptionsForPresentation"
])
check("Sentry.SentryUserFeedbackFormConfiguration", methods: ["copyForPresentation"])
check("Sentry.SentryUserFeedbackThemeConfiguration", methods: ["copyForPresentation"])
check("Sentry.SentryUserFeedbackIntegrationDriver", methods: ["handleShakeGesture", "userCapturedScreenshot"])
check("Sentry.SentryUserFeedbackFormViewModel", methods: [
    "allConstraintsWithView:", "selectScreenshot", "setScreenshotWithImage:attachment:", "setScreenshotLoading:",
    "removeScreenshotTapped", "submitFeedback", "cancel", "updateSubmitButtonAccessibilityHint", "updateMessageCharacterCount",
    "themeElements", "setScrollViewBottomInset:", "updateLayout", "feedbackObject"
])
check("Sentry.SentryUserFeedbackFormController", methods: [
    "showedKeyboardWithNote:", "hidKeyboard", "presentationControllerDidDismiss:", "textFieldShouldReturn:",
    "textFieldDidChangeSelection:", "textViewDidChange:"
], protocols: ["UIAdaptivePresentationControllerDelegate", "UITextFieldDelegate", "UITextViewDelegate"])
#endif

for failure in missing { print("Missing \(failure)") }
guard missing.isEmpty else { exit(1) }

// Exercise the getters only after confirming the selectors exist.
let expected = Data("probe".utf8)
guard let stream = (expected as NSData).value(forKey: "asInputStream") as? InputStream,
      let path = ProcessInfo.processInfo.value(forKey: "processDirectoryPath") as? String,
      !path.isEmpty else {
    print("Invalid NSData.asInputStream or NSProcessInfo.processDirectoryPath")
    exit(1)
}
var bytes = [UInt8](repeating: 0, count: expected.count)
stream.open()
let count = stream.read(&bytes, maxLength: expected.count)
stream.close()
guard count == expected.count, expected.elementsEqual(bytes) else {
    print("NSData.asInputStream returned incorrect bytes")
    exit(1)
}
print("Passed \(checkCount) static SDK category method and conformance checks")
