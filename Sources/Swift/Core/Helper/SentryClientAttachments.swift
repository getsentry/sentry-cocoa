// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Collects the attachments the client sends with an event and runs the attachment processors
/// that integrations register on the client.
@objc @_spi(Private) public final class SentryClientAttachments: NSObject {

    private let processorsMutex = SentryMutex<[SentryClientAttachmentProcessor]>([])
    private let currentScopeStorage: SentryCurrentScopeStorage

    @objc public init(currentScopeStorage: SentryCurrentScopeStorage) {
        self.currentScopeStorage = currentScopeStorage
        super.init()
    }

    /// The registered processors, which conform to `SentryClientAttachmentProcessor`. Typed as
    /// `Any` because Swift can't expose the Objective-C protocol in a public signature.
    @objc public var processors: [Any] {
        processorsMutex.withLock { $0 }
    }

    @objc public func addProcessor(_ processor: Any) {
        guard let processor = processor as? SentryClientAttachmentProcessor else {
            return
        }
        processorsMutex.withLock { $0.append(processor) }
    }

    @objc public func removeProcessor(_ processor: Any) {
        guard let processor = processor as? SentryClientAttachmentProcessor else {
            return
        }
        processorsMutex.withLock { $0.removeAll { $0.isEqual(processor) } }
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
    @objc public func populateHintAttachments(_ hint: Hint, scope: Scope, isFromPreviousProcess: Bool) {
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

    @objc public func processAttachments(_ attachments: [Attachment], for event: Event) -> [Attachment] {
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
            guard let result = processor.processAttachments(processedAttachments, for: event) as? [Attachment] else {
                SentrySDKLog.error("An attachment processor returned objects that aren't attachments. Ignoring its result.")
                continue
            }
            processedAttachments = result
        }

        return processedAttachments
    }
}
// swiftlint:enable missing_docs
