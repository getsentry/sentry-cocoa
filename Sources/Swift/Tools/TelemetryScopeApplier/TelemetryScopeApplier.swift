#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

protocol TelemetryScopeApplier {
    var replayId: String? { get }
    var propagationContextTraceId: SentryId { get }
    var span: Span? { get }
    var userObject: User? { get }
    func getContextForKey(_ key: String) -> [String: Any]?

    /// List of attributes with erased value type for compatibility with public ``Scope``.
    var attributes: [String: Any] { get }

    /// Used for type-safe access of the attributes, uses default implementation in extension
    var attributesDict: [String: SentryAttributeContent] { get }

    func addAttributesToItem<Item: TelemetryItem, Metadata: TelemetryScopeMetadata>(
        _ item: inout Item,
        metadata: Metadata,
        currentScope: (any TelemetryScopeApplier)?
    )
}

extension TelemetryScopeApplier {
    var attributesDict: [String: SentryAttributeContent] {
        self.attributes.mapValues { value in
            SentryAttributeContent.from(anyValue: value)
        }
    }

    func addAttributesToItem<Item: TelemetryItem, Metadata: TelemetryScopeMetadata>(
        _ item: inout Item,
        metadata: Metadata,
        currentScope: (any TelemetryScopeApplier)? = nil
    ) {
        // Extract attributesDict once to avoid multiple getter/setter calls on computed property
        // Each inout parameter access triggers both getter and setter, which is expensive for
        // computed properties that perform dictionary conversions.
        var attributes = item.attributesDict

        addDefaultAttributes(to: &attributes, metadata: metadata)
        addOSAttributes(to: &attributes)
        addDeviceAttributes(to: &attributes)
        addUserAttributes(to: &attributes, metadata: metadata)
        addReplayAttributes(to: &attributes)
        // Custom attributes never override existing keys, so applying the thread-local current
        // scope before the global scope yields: item > current scope > global scope. User,
        // replay, and the other reserved attributes above still come from the global scope.
        currentScope?.addScopeAttributes(to: &attributes)
        addScopeAttributes(to: &attributes)
        addDefaultUserIdIfNeeded(to: &attributes, metadata: metadata)

        // Set the modified dictionary back once
        item.attributesDict = attributes
        // trace_id originates from propagation context (https://develop.sentry.dev/sdk/telemetry/logs/#log-envelope-item-payload).
        // In the common case, span.traceId and propagationContextTraceId match; prefer span.traceId
        // so that trace_id stays consistent with the active span and span_id when a span is present.
        //
        // span_id is set as a top-level field per spec, only set when there is an active span (scope.span).
        // A propagated span_id must not be used.
        //
        // See also:
        // - https://develop.sentry.dev/sdk/telemetry/logs/#log-envelope-item-payload
        // - https://develop.sentry.dev/sdk/telemetry/logs/#tracing
        let effectiveSpan = currentScope?.span ?? span
        item.traceId = effectiveSpan?.traceId ?? propagationContextTraceId
        item.spanId = effectiveSpan?.spanId
    }

    /// Adds only the attributes that still describe an item recorded by a previous process, such
    /// as a MetricKit metric payload delivered a day later.
    ///
    /// The user, the replay, the custom scope attributes and the OS version belong to the running
    /// process, so they are left out, like the client leaves out the scope for events from a
    /// previous process. Attributes the item carries take precedence, so the caller sets the
    /// release and OS version it was recorded with. The trace and span IDs stay untouched.
    func addPreviousProcessAttributesToItem<Item: TelemetryItem, Metadata: TelemetryScopeMetadata>(
        _ item: inout Item,
        metadata: Metadata
    ) {
        var stableAttributes: [String: SentryAttributeContent] = [:]
        addDefaultAttributes(to: &stableAttributes, metadata: metadata)
        // The OS name and the device don't change between app runs on the same device.
        if let osName = getContextForKey(SENTRY_CONTEXT_OS_KEY)?["name"] as? String {
            stableAttributes["os.name"] = .string(osName)
        }
        addDeviceAttributes(to: &stableAttributes)

        item.attributesDict = item.attributesDict.merging(stableAttributes) { itemValue, _ in itemValue }
    }

    private func addDefaultAttributes(to attributes: inout [String: SentryAttributeContent], metadata: any TelemetryScopeMetadata) {
        attributes["sentry.sdk.name"] = .string(SentryMeta.sdkName)
        attributes["sentry.sdk.version"] = .string(SentryMeta.versionString)
        attributes["sentry.environment"] = .string(metadata.environment)
        if let releaseName = metadata.releaseName {
            attributes["sentry.release"] = .string(releaseName)
        }
    }

    private func addOSAttributes(to attributes: inout [String: SentryAttributeContent]) {
        guard let osContext = self.getContextForKey(SENTRY_CONTEXT_OS_KEY) else {
            return
        }
        if let osName = osContext["name"] as? String {
            attributes["os.name"] = .string(osName)
        }
        if let osVersion = osContext["version"] as? String {
            attributes["os.version"] = .string(osVersion)
        }
    }

    private func addDeviceAttributes(to attributes: inout [String: SentryAttributeContent]) {
        guard let deviceContext = self.getContextForKey(SENTRY_CONTEXT_DEVICE_KEY) else {
            return
        }
        // For Apple devices, brand is always "Apple"
        attributes["device.brand"] = .string("Apple")

        if let deviceModel = deviceContext["model"] as? String {
            attributes["device.model"] = .string(deviceModel)
        }
        if let deviceFamily = deviceContext["family"] as? String {
            attributes["device.family"] = .string(deviceFamily)
        }
    }

    private func addUserAttributes(to attributes: inout [String: SentryAttributeContent], metadata _: any TelemetryScopeMetadata) {
        if let userId = userObject?.userId {
            attributes["user.id"] = .string(userId)
        }
        if let userName = userObject?.name {
            attributes["user.name"] = .string(userName)
        }
        if let userEmail = userObject?.email {
            attributes["user.email"] = .string(userEmail)
        }
    }

    private func addReplayAttributes(to attributes: inout [String: SentryAttributeContent]) {
#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS)
        if let scopeReplayId = replayId {
            // Session mode: use scope replay ID
            attributes["sentry.replay_id"] = .string(scopeReplayId)
        }
#endif
#endif
    }

    private func addScopeAttributes(to attributes: inout [String: SentryAttributeContent]) {
        // Scope attributes should not override any existing attribute in the item
        for (key, value) in self.attributesDict where attributes[key] == nil {
            attributes[key] = value
        }
    }

    private func addDefaultUserIdIfNeeded(
        to attributes: inout [String: SentryAttributeContent],
        metadata: any TelemetryScopeMetadata
    ) {
        guard attributes["user.id"] == nil && attributes["user.name"] == nil && attributes["user.email"] == nil else {
            return
        }

        guard metadata.shouldAddDefaultUserId else {
            return
        }
        if let installationId = metadata.installationId {
            // We only want to set the id if the customer didn't set a user so we at least set something to
            // identify the user.
            attributes["user.id"] = .string(installationId)
        }
    }
}

extension Scope: TelemetryScopeApplier {}
