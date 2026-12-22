import Foundation

/// Adds or removes the attachments the client sends with an event. Integrations register
/// processors on the client.
protocol SentryClientAttachmentProcessor: AnyObject {
    func processAttachments(_ attachments: [Attachment], for event: Event) -> [Attachment]
}

/// Collects the attachments the client sends with an event and runs the attachment processors
/// that integrations register on the client.
final class SentryClientAttachments {

    private let processorsMutex = SentryMutex<[SentryClientAttachmentProcessor]>([])
    private let currentScopeStorage: SentryCurrentScopeStorage

    init(currentScopeStorage: SentryCurrentScopeStorage) {
        self.currentScopeStorage = currentScopeStorage
    }

    var processors: [SentryClientAttachmentProcessor] {
        processorsMutex.withLock { $0 }
    }

    func addProcessor(_ processor: SentryClientAttachmentProcessor) {
        processorsMutex.withLock { $0.append(processor) }
    }

    func removeProcessor(_ processor: SentryClientAttachmentProcessor) {
        processorsMutex.withLock { $0.removeAll { $0 === processor } }
    }

    /// Populates the hint's attachments with the ones the SDK sends with the event.
    ///
    /// The hint's attachments must be populated before preparing the event runs the `beforeSend`
    /// callback, so the callback can add and remove attachments. After the callback returns, the
    /// hint's attachment list is authoritative and is what the SDK sends.
    ///
    /// Fatal events and other events from a previous process are captured on a later launch, so the
    /// scope's attachments belong to the running process and not to the one they describe. Only
    /// attachments the SDK captured for the event, such as crash-time screenshots, are sent with
    /// them; the `beforeSend` callback can still add more.
    func populateHintAttachments(_ hint: Hint, scope: Scope, isFromPreviousProcess: Bool) {
        var allAttachments = scope.crashReportAttachments
        if !isFromPreviousProcess {
            allAttachments.append(contentsOf: scope.attachments)
            if let currentScope = currentScopeStorage.scope() {
                for attachment in currentScope.attachments where !allAttachments.contains(where: { $0 === attachment }) {
                    allAttachments.append(attachment)
                }
            }
        }
        allAttachments.append(contentsOf: hint.attachments)
        hint.attachments = allAttachments
    }

    func processAttachments(_ attachments: [Attachment], for event: Event) -> [Attachment] {
        // Integrations add and remove processors on SDK start and close, which can run concurrently
        // with capturing an event on any thread. Run the processors on a copy taken under the lock,
        // so they don't run while the lock is held.
        let processors = processorsMutex.withLock { $0 }

        var processedAttachments = attachments
        for processor in processors {
            // Keep chaining the processed attachments so each processor works on the output of the
            // previous one. This is necessary so each processor can add and remove attachments.
            //
            // Important: This means the order of adding processors matters and relies on the
            // initialization order of the integrations. At this point in time the attachment
            // processors are only adding attachments, therefore we can ignore this restriction for
            // now.
            processedAttachments = processor.processAttachments(processedAttachments, for: event)
        }

        return processedAttachments
    }
}
