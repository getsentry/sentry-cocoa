#import <Foundation/Foundation.h>

// Platform detection and shared macros
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif

// --- Enums (no dependencies) ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCAttachmentType.h"
#    import "SentryObjCError.h"
#    import "SentryObjCFeedbackSource.h"
#    import "SentryObjCLastRunStatus.h"
#    import "SentryObjCLevel.h"
#    import "SentryObjCLogLevel.h"
#    import "SentryObjCProfileLifecycle.h"
#    import "SentryObjCReplayQuality.h"
#    import "SentryObjCSampleDecision.h"
#    import "SentryObjCSpanStatus.h"
#    import "SentryObjCTransactionNameSource.h"
#else
#    import <SentryObjC/SentryObjCAttachmentType.h>
#    import <SentryObjC/SentryObjCError.h>
#    import <SentryObjC/SentryObjCFeedbackSource.h>
#    import <SentryObjC/SentryObjCLastRunStatus.h>
#    import <SentryObjC/SentryObjCLevel.h>
#    import <SentryObjC/SentryObjCLogLevel.h>
#    import <SentryObjC/SentryObjCProfileLifecycle.h>
#    import <SentryObjC/SentryObjCReplayQuality.h>
#    import <SentryObjC/SentryObjCSampleDecision.h>
#    import <SentryObjC/SentryObjCSpanStatus.h>
#    import <SentryObjC/SentryObjCTransactionNameSource.h>
#endif

// --- Data carriers ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCAttributeContent.h"
#    import "SentryObjCMetric.h"
#    import "SentryObjCMetricValue.h"
#    import "SentryObjCRedactRegionType.h"
#    import "SentryObjCUnit.h"
#else
#    import <SentryObjC/SentryObjCAttributeContent.h>
#    import <SentryObjC/SentryObjCMetric.h>
#    import <SentryObjC/SentryObjCMetricValue.h>
#    import <SentryObjC/SentryObjCRedactRegionType.h>
#    import <SentryObjC/SentryObjCUnit.h>
#endif

// --- Leaf types (no wrapper dependencies) ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCBaggage.h"
#    import "SentryObjCDebugImage.h"
#    import "SentryObjCFrame.h"
#    import "SentryObjCGeo.h"
#    import "SentryObjCHttpStatusCodeRange.h"
#    import "SentryObjCId.h"
#    import "SentryObjCMeasurementUnit.h"
#    import "SentryObjCMechanismContext.h"
#    import "SentryObjCMessage.h"
#    import "SentryObjCNSError.h"
#    import "SentryObjCPropagationContext.h"
#    import "SentryObjCRequest.h"
#    import "SentryObjCSpanId.h"
#    import "SentryObjCTraceHeader.h"
#else
#    import <SentryObjC/SentryObjCBaggage.h>
#    import <SentryObjC/SentryObjCDebugImage.h>
#    import <SentryObjC/SentryObjCFrame.h>
#    import <SentryObjC/SentryObjCGeo.h>
#    import <SentryObjC/SentryObjCHttpStatusCodeRange.h>
#    import <SentryObjC/SentryObjCId.h>
#    import <SentryObjC/SentryObjCMeasurementUnit.h>
#    import <SentryObjC/SentryObjCMechanismContext.h>
#    import <SentryObjC/SentryObjCMessage.h>
#    import <SentryObjC/SentryObjCNSError.h>
#    import <SentryObjC/SentryObjCPropagationContext.h>
#    import <SentryObjC/SentryObjCRequest.h>
#    import <SentryObjC/SentryObjCSpanId.h>
#    import <SentryObjC/SentryObjCTraceHeader.h>
#endif

// --- Composite types (depend on leaf types) ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCAttachment.h"
#    import "SentryObjCBreadcrumb.h"
#    import "SentryObjCException.h"
#    import "SentryObjCHint.h"
#    import "SentryObjCMechanism.h"
#    import "SentryObjCStacktrace.h"
#    import "SentryObjCThread.h"
#    import "SentryObjCUser.h"
#else
#    import <SentryObjC/SentryObjCAttachment.h>
#    import <SentryObjC/SentryObjCBreadcrumb.h>
#    import <SentryObjC/SentryObjCException.h>
#    import <SentryObjC/SentryObjCHint.h>
#    import <SentryObjC/SentryObjCMechanism.h>
#    import <SentryObjC/SentryObjCStacktrace.h>
#    import <SentryObjC/SentryObjCThread.h>
#    import <SentryObjC/SentryObjCUser.h>
#endif

// --- Span context hierarchy ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCSpanContext.h"
#    import "SentryObjCTransactionContext.h"
#else
#    import <SentryObjC/SentryObjCSpanContext.h>
#    import <SentryObjC/SentryObjCTransactionContext.h>
#endif

// --- Higher-level types ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCEvent.h"
#    import "SentryObjCFeedback.h"
#    import "SentryObjCSamplingContext.h"
#    import "SentryObjCScope.h"
#    import "SentryObjCSpan.h"
#    import "SentryObjCTraceContext.h"
#    import "SentryObjCTransaction.h"
#else
#    import <SentryObjC/SentryObjCEvent.h>
#    import <SentryObjC/SentryObjCFeedback.h>
#    import <SentryObjC/SentryObjCSamplingContext.h>
#    import <SentryObjC/SentryObjCScope.h>
#    import <SentryObjC/SentryObjCSpan.h>
#    import <SentryObjC/SentryObjCTraceContext.h>
#    import <SentryObjC/SentryObjCTransaction.h>
#endif

// --- Attribute and log types ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCAttribute.h"
#    import "SentryObjCLog.h"
#    import "SentryObjCLogger.h"
#else
#    import <SentryObjC/SentryObjCAttribute.h>
#    import <SentryObjC/SentryObjCLog.h>
#    import <SentryObjC/SentryObjCLogger.h>
#endif

// --- Data collection types ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDataCollectionHttpBodyType.h"
#    import "SentryObjCDataCollectionHttpHeaderCollectionOptions.h"
#    import "SentryObjCDataCollectionKeyValueCollectionBehavior.h"
#    import "SentryObjCDataCollectionKeyValueCollectionMode.h"
#    import "SentryObjCDataCollectionOptions.h"
#else
#    import <SentryObjC/SentryObjCDataCollectionHttpBodyType.h>
#    import <SentryObjC/SentryObjCDataCollectionHttpHeaderCollectionOptions.h>
#    import <SentryObjC/SentryObjCDataCollectionKeyValueCollectionBehavior.h>
#    import <SentryObjC/SentryObjCDataCollectionKeyValueCollectionMode.h>
#    import <SentryObjC/SentryObjCDataCollectionOptions.h>
#endif

// --- MetricKit types ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCMetricKitDiagnosticReport.h"
#    import "SentryObjCMetricKitMetricReport.h"
#    import "SentryObjCMetricKitOptions.h"
#else
#    import <SentryObjC/SentryObjCMetricKitDiagnosticReport.h>
#    import <SentryObjC/SentryObjCMetricKitMetricReport.h>
#    import <SentryObjC/SentryObjCMetricKitOptions.h>
#endif

// --- Configuration ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCExperimentalOptions.h"
#    import "SentryObjCMetricKitOptions.h"
#    import "SentryObjCMetricOptions.h"
#    import "SentryObjCOptions.h"
#    import "SentryObjCPrivacyOptions.h"
#    import "SentryObjCProfileOptions.h"
#    import "SentryObjCReplayOptions.h"
#    import "SentryObjCUserFeedbackConfiguration.h"
#    import "SentryObjCUserFeedbackFormConfiguration.h"
#    import "SentryObjCUserFeedbackFormElementOutlineStyle.h"
#    import "SentryObjCUserFeedbackThemeConfiguration.h"
#else
#    import <SentryObjC/SentryObjCExperimentalOptions.h>
#    import <SentryObjC/SentryObjCMetricKitOptions.h>
#    import <SentryObjC/SentryObjCMetricOptions.h>
#    import <SentryObjC/SentryObjCOptions.h>
#    import <SentryObjC/SentryObjCPrivacyOptions.h>
#    import <SentryObjC/SentryObjCProfileOptions.h>
#    import <SentryObjC/SentryObjCReplayOptions.h>
#    import <SentryObjC/SentryObjCUserFeedbackConfiguration.h>
#    import <SentryObjC/SentryObjCUserFeedbackFormConfiguration.h>
#    import <SentryObjC/SentryObjCUserFeedbackFormElementOutlineStyle.h>
#    import <SentryObjC/SentryObjCUserFeedbackThemeConfiguration.h>
#endif

// --- API surfaces ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCFeedbackApi.h"
#    import "SentryObjCFeedbackForm.h"
#    import "SentryObjCMetricsApi.h"
#    import "SentryObjCReplayApi.h"
#    import "SentryObjCWebViewTracing.h"
#else
#    import <SentryObjC/SentryObjCFeedbackApi.h>
#    import <SentryObjC/SentryObjCFeedbackForm.h>
#    import <SentryObjC/SentryObjCMetricsApi.h>
#    import <SentryObjC/SentryObjCReplayApi.h>
#    import <SentryObjC/SentryObjCWebViewTracing.h>
#endif

// --- Internal API (hybrid SDK structured API) ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCInternalApi.h"
#    import "SentryObjCInternalAppStartApi.h"
#    import "SentryObjCInternalBreadcrumbApi.h"
#    import "SentryObjCInternalCrashApi.h"
#    import "SentryObjCInternalDebugApi.h"
#    import "SentryObjCInternalEnvelopeApi.h"
#    import "SentryObjCInternalPerformanceApi.h"
#    import "SentryObjCInternalProfilingApi.h"
#    import "SentryObjCInternalReplayApi.h"
#    import "SentryObjCInternalScopeApi.h"
#    import "SentryObjCInternalScreenApi.h"
#    import "SentryObjCInternalScreenshotApi.h"
#    import "SentryObjCInternalSdkApi.h"
#    import "SentryObjCInternalSerializerApi.h"
#    import "SentryObjCInternalStacktraceApi.h"
#    import "SentryObjCInternalSwizzleApi.h"
#    import "SentryObjCInternalUserApi.h"
#    import "SentryObjCInternalViewHierarchyApi.h"
#else
#    import <SentryObjC/SentryObjCInternalApi.h>
#    import <SentryObjC/SentryObjCInternalAppStartApi.h>
#    import <SentryObjC/SentryObjCInternalBreadcrumbApi.h>
#    import <SentryObjC/SentryObjCInternalCrashApi.h>
#    import <SentryObjC/SentryObjCInternalDebugApi.h>
#    import <SentryObjC/SentryObjCInternalEnvelopeApi.h>
#    import <SentryObjC/SentryObjCInternalPerformanceApi.h>
#    import <SentryObjC/SentryObjCInternalProfilingApi.h>
#    import <SentryObjC/SentryObjCInternalReplayApi.h>
#    import <SentryObjC/SentryObjCInternalScopeApi.h>
#    import <SentryObjC/SentryObjCInternalScreenApi.h>
#    import <SentryObjC/SentryObjCInternalScreenshotApi.h>
#    import <SentryObjC/SentryObjCInternalSdkApi.h>
#    import <SentryObjC/SentryObjCInternalSerializerApi.h>
#    import <SentryObjC/SentryObjCInternalStacktraceApi.h>
#    import <SentryObjC/SentryObjCInternalSwizzleApi.h>
#    import <SentryObjC/SentryObjCInternalUserApi.h>
#    import <SentryObjC/SentryObjCInternalViewHierarchyApi.h>
#endif

// --- Envelope types (SPI for hybrid SDKs) ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCEnvelope.h"
#    import "SentryObjCEnvelopeHeader.h"
#    import "SentryObjCEnvelopeItem.h"
#else
#    import <SentryObjC/SentryObjCEnvelope.h>
#    import <SentryObjC/SentryObjCEnvelopeHeader.h>
#    import <SentryObjC/SentryObjCEnvelopeItem.h>
#endif

// --- Entry points ---
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCClient.h"
#    import "SentryObjCHub.h"
#    import "SentryObjCSDK.h"
#else
#    import <SentryObjC/SentryObjCClient.h>
#    import <SentryObjC/SentryObjCHub.h>
#    import <SentryObjC/SentryObjCSDK.h>
#endif
