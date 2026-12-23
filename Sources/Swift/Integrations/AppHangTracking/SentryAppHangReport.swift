import Foundation

struct SentryAppHangReport {
    let episode: SentryHangPersistence.Episode
    let isFatal: Bool

    var id: UUID { episode.episode.id }
    var observedAt: Date { episode.episode.observedAt }
}
