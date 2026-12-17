internal import _SentryPrivate
import Foundation

/// For proper statistics in release health, every session must be sent with its init flag exactly
/// once. Relay doesn't require the init to arrive before other updates of the same session, but if
/// the init is dropped, the session is missing from the totals while its errors and crashes still
/// count. Therefore, we can't drop a session init. The @c SentryFileManager deletes an envelope once
/// the maximum amount of envelopes is stored. When this happens and the envelope to delete contains
/// a session init we look for the next envelope containing a session update for the same session.
/// If such a session envelope is found we migrate the init flag. If none is found we delete the
/// envelope. We don't migrate other envelope items as events.
@_spi(Private) @objc public final class SentryMigrateSessionInit: NSObject {

    /// Checks if the envelope of the passed file path contains an envelope item with a session init. If
    /// it does it iterates over all envelopes and looks for a session with the same session id. If such
    /// a session is found the init flag is set to @c true, the envelope is updated with keeping other
    /// envelope items and headers, and the updated envelope is stored to the disk keeping its path.
    /// @param envelope The envelope to delete
    /// @param envelopesDirPath The path of the directory where the envelopes are stored.
    /// @param envelopeFilePaths An array containing the file paths of envelopes to check if they contain
    /// a session init.
    /// @return @c true if the function migrated the session init. @c false if not.
    @discardableResult @objc(migrateSessionInit:envelopesDirPath:envelopeFilePaths:) public static func migrateSessionInit(envelope: SentryEnvelope?, envelopesDirPath: String, envelopeFilePaths: [String]) -> Bool {
        migrateSessionInit(envelope: envelope, envelopesDirPath: envelopesDirPath, envelopeFilePaths: envelopeFilePaths) { _, _ in }
    }

    static func migrateSessionInit(
        envelope: SentryEnvelope?,
        envelopesDirPath: String,
        envelopeFilePaths: [String],
        onMigration: (String, SentryEnvelopeItem) -> Void
    ) -> Bool {
        guard let envelope else { return false }
        for item in envelope.items where item.header.type == SentryEnvelopeItemTypes.session {
            guard let data = item.data, let session = SentrySerializationSwift.session(with: data), session.flagInit?.boolValue == true else { continue }
            for file in envelopeFilePaths {
                let path = (envelopesDirPath as NSString).appendingPathComponent(file)
                guard let data = FileManager.default.contents(atPath: path), let candidate = SentrySerializationSwift.envelope(with: data) else { continue }
                if setInitFlagIfContainsSameSessionId(sessionId: session.sessionId, envelope: candidate, envelopeFilePath: path) {
                    onMigration(path, item)
                    return true
                }
            }
        }
        return false
    }

    private static func setInitFlagIfContainsSameSessionId(sessionId: UUID, envelope: SentryEnvelope, envelopeFilePath: String) -> Bool {
        for item in envelope.items {
            if item.header.type == SentryEnvelopeItemTypes.session {
                guard let data = item.data else {
                    SentrySDKLog.warning("Could not migrate session init, because the envelope item has no data.")
                    continue
                }
                if let localSession = SentrySerializationSwift.session(with: data), localSession.sessionId == sessionId {
                    localSession.setFlagInit()
                    return Self.storeSessionInit(envelope: envelope, session: localSession, envelopeFilePath: envelopeFilePath)
                }
            }
        }
        return false
    }
    
    private static func storeSessionInit(envelope originalEnvelope: SentryEnvelope, session: SentrySession, envelopeFilePath: String) -> Bool {
        
        let envelopeItemsWithUpdatedSession = Self.replaceSessionEnvelopeItem(session: session, onEnvelope: originalEnvelope)
        let envelopeWithInitFlag = SentryEnvelope(header: originalEnvelope.header, items: envelopeItemsWithUpdatedSession)
        guard let data = SentrySerializationSwift.data(with: envelopeWithInitFlag) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: envelopeFilePath), options: .atomic)
            return true
        } catch {
            SentrySDKLog.error("Could not migrate session init, because storing the updated envelope failed: \(error)")
            return false
        }
    }
    
    private static func replaceSessionEnvelopeItem(session: SentrySession, onEnvelope envelope: SentryEnvelope) -> [SentryEnvelopeItem] {
        var itemsWithoutSession = envelope.items.filter { $0.header.type != SentryEnvelopeItemTypes.session }
        let sessionEnvelopeItem = SentryEnvelopeItem(session: session)
        itemsWithoutSession.append(sessionEnvelopeItem)
        return itemsWithoutSession
    }
    
}
