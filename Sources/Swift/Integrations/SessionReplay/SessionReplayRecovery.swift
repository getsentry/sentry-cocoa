#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import Foundation

/// Configuration for recovering a previous session replay after a crash or app restart.
private struct PreviousReplayConfig {
    let type: SentryReplayType
    let segmentId: Int
    let dateInterval: DateInterval
}

/// Handles recovery of session replay from previous app sessions, including crash replays.
struct SessionReplayRecovery {
    
    private let replayOptions: SentryReplayOptions
    private let random: SentryRandomProtocol
    private let replayProcessingQueue: SentryDispatchQueueWrapper
    private let replayAssetWorkerQueue: SentryDispatchQueueWrapper
    private let replayFileManager: SessionReplayFileManager
    private var breadcrumbConverter: SentryReplayBreadcrumbConverter
    private let idleGate: SentryReplayRecoveryIdleGate
    
    init(
        replayOptions: SentryReplayOptions,
        random: SentryRandomProtocol,
        replayProcessingQueue: SentryDispatchQueueWrapper,
        replayAssetWorkerQueue: SentryDispatchQueueWrapper,
        replayFileManager: SessionReplayFileManager,
        breadcrumbConverter: SentryReplayBreadcrumbConverter,
        idleGate: SentryReplayRecoveryIdleGate
    ) {
        self.replayOptions = replayOptions
        self.random = random
        self.replayProcessingQueue = replayProcessingQueue
        self.replayAssetWorkerQueue = replayAssetWorkerQueue
        self.replayFileManager = replayFileManager
        self.breadcrumbConverter = breadcrumbConverter
        self.idleGate = idleGate
    }

    mutating func updateBreadcrumbConverter(_ breadcrumbConverter: SentryReplayBreadcrumbConverter) {
        self.breadcrumbConverter = breadcrumbConverter
    }
    
    // MARK: - Recovery

    /// Send the cached frames from a previous session that eventually crashed.
    func resumePreviousSessionReplay(_ event: Event) {
        SentrySDKLog.debug("[Session Replay] Resuming previous session replay")
        guard let dir = replayFileManager.replayDirectory(),
              let jsonObject = replayFileManager.lastReplayInfo() else {
            SentrySDKLog.debug("[Session Replay] No last replay info found, not resuming previous session replay")
            return
        }

        let replayId = parseReplayId(from: jsonObject)
        
        guard let path = jsonObject["path"] as? String else {
            SentrySDKLog.error("[Session Replay] Failed to read path from last replay")
            return
        }

        let lastReplayURL = dir.appendingPathComponent(path)

        guard let previousReplayConfig = loadPreviousReplayConfig(from: lastReplayURL, jsonObject: jsonObject) else {
            return
        }

        // Same-process exclusivity. Keep replay.last on disk until encode finishes so a
        // kill during the queued encode can still recover on the next launch.
        guard idleGate.tryClaim() else {
            return
        }

        var eventContext = event.context ?? [:]
        eventContext["replay"] = ["replay_id": replayId.sentryIdString]
        event.context = eventContext

        let breadcrumbs = event.breadcrumbs ?? []
        // Startup-crash report processing runs on the SDK init thread. Encoding waits on
        // AVAssetWriter and must run on `replayProcessingQueue`. Signal idle when that
        // work finishes so the crash reporter can flush without owning replay.
        idleGate.begin()
        replayProcessingQueue.dispatchAsync {
            defer { self.idleGate.end() }
            self.createAndSendPreviousReplayVideos(
                replayId: replayId,
                lastReplayURL: lastReplayURL,
                config: previousReplayConfig,
                breadcrumbs: breadcrumbs
            )

            do {
                try FileManager.default.removeItem(at: lastReplayURL)
                SentrySDKLog.debug("[Session Replay] Deleted last replay file at path: \(lastReplayURL)")
            } catch {
                SentrySDKLog.warning("[Session Replay] Could not delete last replay file at path: \(lastReplayURL), error : \(error.localizedDescription)")
            }
            self.replayFileManager.claimLastReplayInfo()
        }
    }
    
    // MARK: - Parsing
    
    private func parseReplayId(from jsonObject: [String: Any]) -> SentryId {
        if let replayIdString = jsonObject["replayId"] as? String {
            return SentryId(uuidString: replayIdString)
        }
        return SentryId()
    }
    
    // MARK: - Configuration Loading
    
    private func loadPreviousReplayConfig(
        from lastReplayURL: URL,
        jsonObject: [String: Any]
    ) -> PreviousReplayConfig? {
        var crashInfo = SentryCrashReplay()
        let crashInfoPath = lastReplayURL.appendingPathComponent("crashInfo").path
        let hasCrashSafeInfo = sentrySessionReplaySync_readInfo(&crashInfo, crashInfoPath)
        let hasCompletedSegment = hasCrashSafeInfo && crashInfo.lastSegmentEnd > 0

        // Persisted JSON is the fallback for legacy crash-info files without a replay type.
        let persistedType: SentryReplayType?
        switch jsonObject["replayType"] as? String {
        case "session": persistedType = .session
        case "buffer": persistedType = .buffer
        default: persistedType = nil
        }
        let crashSafeType = hasCrashSafeInfo ? SentryReplayType(crashReplayType: crashInfo.replayType) : nil
        let type = hasCompletedSegment ? .session : (crashSafeType ?? persistedType ?? .buffer)
        let duration = hasCompletedSegment
            ? replayOptions.sessionSegmentDuration
            : replayOptions.errorReplayDuration
        let segmentId = hasCompletedSegment ? Int(crashInfo.segmentId) + 1 : 0

        if type == .buffer {
            SentrySDKLog.debug("[Session Replay] Previous session replay is a buffer, using error sample rate")
            let errorSampleRate = (jsonObject["errorSampleRate"] as? NSNumber)?.doubleValue ?? 0
            if random.nextNumber() >= errorSampleRate {
                SentrySDKLog.info("[Session Replay] Buffer session replay event not sampled, dropping replay")
                return nil
            }
        }

        let resumeReplayMaker = createResumeReplayMaker(from: lastReplayURL)
        
        let dateInterval: DateInterval
        if hasCompletedSegment {
            let beginning = Date(timeIntervalSinceReferenceDate: crashInfo.lastSegmentEnd)
            dateInterval = DateInterval(start: beginning, duration: duration)
        } else {
            guard let frameInterval = resumeReplayMaker.recoveredFrameDateInterval else {
                SentrySDKLog.debug("[Session Replay] No frames to send, dropping replay")
                return nil
            }
            let end = frameInterval.end.addingTimeInterval(1.0 / Double(replayOptions.frameRate))
            let beginning = max(frameInterval.start, end.addingTimeInterval(-duration))
            dateInterval = DateInterval(start: beginning, end: end)
        }
        
        return PreviousReplayConfig(
            type: type,
            segmentId: segmentId,
            dateInterval: dateInterval
        )
    }
    
    // MARK: - Replay Maker
    
    private func createResumeReplayMaker(from lastReplayURL: URL) -> SentryOnDemandReplay {
        let resumeReplayMaker = SentryOnDemandReplay(
            withContentFrom: lastReplayURL.path,
            processingQueue: replayProcessingQueue,
            assetWorkerQueue: replayAssetWorkerQueue
        )
        resumeReplayMaker.bitRate = replayOptions.replayBitRate
        resumeReplayMaker.videoScale = replayOptions.sizeScale
        resumeReplayMaker.frameRate = Int(replayOptions.frameRate)
        return resumeReplayMaker
    }
    
    // MARK: - Video Creation and Sending
    
    private func createAndSendPreviousReplayVideos(
        replayId: SentryId,
        lastReplayURL: URL,
        config: PreviousReplayConfig,
        breadcrumbs: [Breadcrumb]
    ) {
        let resumeReplayMaker = createResumeReplayMaker(from: lastReplayURL)
        let videos = resumeReplayMaker.createVideoWith(
            beginning: config.dateInterval.start,
            end: config.dateInterval.end
        )

        SentrySDKLog.debug("[Session Replay] Created replay with \(videos.count) video segments")

        guard !videos.isEmpty else {
            SentrySDKLog.error("[Session Replay] Could not create replay video, reason: no videos available")
            return
        }

        // For each segment we need to create a new event with the video.
        var currentSegmentId = config.segmentId
        var currentType = config.type
        for video in videos {
            captureVideo(
                video,
                replayId: replayId,
                segmentId: currentSegmentId,
                type: currentType,
                breadcrumbs: breadcrumbs
            )
            currentSegmentId += 1
            // type buffer is only for the first segment
            currentType = .session
        }
    }

    private func captureVideo(
        _ video: SentryVideoInfo,
        replayId: SentryId,
        segmentId: Int,
        type: SentryReplayType,
        breadcrumbs: [Breadcrumb]
    ) {
        let replayEvent = SentryReplayEvent(
            eventId: replayId,
            replayStartTimestamp: video.start,
            replayType: type,
            segmentId: segmentId
        )
        replayEvent.timestamp = video.end

        let recording = SentryReplayRecording(
            segmentId: segmentId,
            video: video,
            extraEvents: breadcrumbConverter.convert(breadcrumbs, from: video.start, until: video.end)
        )

        SentrySDKInternal.currentHub().captureReplayEvent(
            replayEvent,
            replayRecording: recording,
            video: video.path
        )

        do {
            try FileManager.default.removeItem(at: video.path)
        } catch {
            SentrySDKLog.warning("[Session Replay] Could not delete replay segment from disk: \(error.localizedDescription)")
        }
    }
}

#endif // (os(iOS) || os(tvOS)) && !SENTRY_NO_UI_FRAMEWORK
