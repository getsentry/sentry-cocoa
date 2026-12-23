import Foundation

extension SentryMmapHangPersistence {
    /// On-disk evidence for one hang.
    enum Episode {
        static let fileLayout = SentryHangFileLayout.File(
            fileName: "episode.bin",
            signature: .init(magic: 0x5045_4853, version: 1) // 0x53 0x48 0x45 0x50 = SHEP (Sentry Hang Episode)
        )

        static let byteCount = HeaderLayout.byteCount + 2 * BodyLayout.byteCount

        /// Episode header (64 bytes). Offsets are relative to the start of the file.
        /// The recording process advances the generation. A later launch can flag a fatal hang
        /// without changing the last observation.
        ///
        /// ```text
        /// 0x00            0x08            0x10           0x20
        /// +---------------+---------------+--------------+
        /// | Signature     | Generation    | Episode ID   |
        /// | atomic UInt64 | atomic UInt64 | 16 raw bytes |
        /// +---------------+---------------+--------------+
        ///
        /// 0x20           0x30                 0x38                    0x40
        /// +--------------+--------------------+-----------------------+
        /// | Run ID       | Start time         | Flags                 |
        /// | 16 raw bytes | Double bit pattern | atomic UInt64         |
        /// +--------------+--------------------+-----------------------+
        /// ```
        enum HeaderLayout {
            static let byteCount = Offset.flags + SentryMappedBytes.bytesPerWord

            enum Offset {
                /// Format identifier checked before interpreting the rest of the header.
                static let signature = 0
                /// Zero means unpublished. Odd generations select the second slot, even ones the first.
                static let generation = signature + SentryMappedBytes.bytesPerWord
                /// UUID matching the collection directory and the diagnostic tables.
                static let episodeID = generation + SentryMappedBytes.bytesPerWord
                /// UUID of the process run that observed the hang, used to match the previous app state.
                static let runID = episodeID + SentryMappedBytes.bytesPerUuid
                /// Estimated start of the run-loop iteration in Unix seconds.
                static let startedAt = runID + SentryMappedBytes.bytesPerUuid
                static let flags = startedAt + SentryMappedBytes.bytesPerWord
            }
        }

        private struct Flags: OptionSet {
            let rawValue: UInt64

            static let crashHandlerEnabled = Self(rawValue: 1)
            static let inferredFatal = Self(rawValue: 2)
        }

        /// Preserve the classification for retries after the previous app state rotates.
        static func markInferredFatal(in directory: URL, id: SentryHangPersistence.ID) throws {
            let mapping = try SentryHangMappedEpisodeBytes(updating: directory, collectionID: id)
            guard let checkpoint = try Reader().read(from: mapping),
                  checkpoint.episode.outcome == .ongoing, checkpoint.crashHandlerEnabled else {
                throw SentryHangMappedStorageError.invalidLayout
            }
            let flags: Flags = [.crashHandlerEnabled, .inferredFatal]
            mapping.file.publishCounter(flags.rawValue, at: HeaderLayout.Offset.flags)
        }

        /// Episode record (64 bytes). Two slots follow the header. Offsets are relative to each slot.
        /// Dates are Unix seconds and durations are seconds, stored as `Double` bit patterns.
        ///
        /// ```text
        /// 0x00     0x08          0x10       0x18              0x20
        /// +--------+-------------+----------+-----------------+
        /// | Outcome| Observed at | Duration | Profiling start |
        /// | UInt64 | Double      | Double   | Double          |
        /// +--------+-------------+----------+-----------------+
        ///
        /// 0x20            0x28             0x30           0x38                0x40
        /// +---------------+----------------+--------------+-------------------+
        /// | Profiling end | Foreground end | Backgrounded | Recovery observed |
        /// | Double        | Double         | Double       | Double            |
        /// +---------------+----------------+--------------+-------------------+
        /// ```
        private enum BodyLayout {
            static let byteCount = Offset.recoveredAt + SentryMappedBytes.bytesPerWord
            /// Only this NaN bit pattern denotes an absent optional date. Other nonfinite values are invalid.
            static let missingDate = Double.nan.bitPattern

            enum Offset {
                /// Raw value of `SentryAppHangEpisode.Outcome` at this observation.
                static let outcome = 0
                /// Latest observation, not necessarily the instant the run loop resumed.
                static let observedAt = outcome + SentryMappedBytes.bytesPerWord
                /// Measured foreground delay, excluding time spent waiting for recovery after deactivation.
                static let duration = observedAt + SentryMappedBytes.bytesPerWord
                /// When sampling began, if a profiler started.
                static let profilingStartedAt = duration + SentryMappedBytes.bytesPerWord
                /// When sampling stopped, which can precede recovery or interruption.
                static let profilingEndedAt = profilingStartedAt + SentryMappedBytes.bytesPerWord
                /// When foreground observation first stopped, if it has ended.
                static let foregroundEndedAt = profilingEndedAt + SentryMappedBytes.bytesPerWord
                /// When background entry was confirmed, if observed. Deactivation alone is insufficient.
                static let backgroundedAt = foregroundEndedAt + SentryMappedBytes.bytesPerWord
                /// When the tracker observed recovery, if the run loop returned to waiting.
                static let recoveredAt = backgroundedAt + SentryMappedBytes.bytesPerWord
            }
        }

        /// Writes the inactive slot before publishing its generation to recovery readers.
        struct Writer {
            private let file: SentryMappedBytes

            init(episode: SentryHangMappedEpisodeBytes) {
                file = episode.file
            }

            /// Publishes a checkpoint for the same episode and run. The caller must serialize updates.
            /// A failed write leaves the previously published generation unchanged.
            func publish(_ record: SentryHangPersistence.Episode) throws {
                let previous = file.counter(at: HeaderLayout.Offset.generation)
                let (generation, overflowed) = previous.addingReportingOverflow(1)
                guard !overflowed else { throw SentryHangPersistence.WriteError.capacityExceeded }
                if previous == 0 {
                    try writeHeader(record)
                }
                writeRecord(record, at: Episode.recordOffset(generation))
                // If the process exits mid-write, the previous slot is still selected and intact.
                file.publishCounter(generation, at: HeaderLayout.Offset.generation)
            }

            private func writeHeader(_ record: SentryHangPersistence.Episode) throws {
                guard let runID = UUID(uuidString: record.runId.rawValue) else {
                    throw SentryHangPersistence.WriteError.invalidRunID
                }
                file.storeUUID(record.episode.id, at: HeaderLayout.Offset.episodeID)
                file.storeUUID(runID, at: HeaderLayout.Offset.runID)
                file.storeWord(record.episode.startedAt.timeIntervalSince1970.bitPattern, at: HeaderLayout.Offset.startedAt)
                file.publishCounter(record.crashHandlerEnabled ? Flags.crashHandlerEnabled.rawValue : 0, at: HeaderLayout.Offset.flags)
            }

            private func writeRecord(_ record: SentryHangPersistence.Episode, at offset: Int) {
                let episode = record.episode
                file.storeWord(episode.outcome.rawValue, at: offset + BodyLayout.Offset.outcome)
                file.storeWord(episode.observedAt.timeIntervalSince1970.bitPattern, at: offset + BodyLayout.Offset.observedAt)
                file.storeWord(episode.duration.timeInterval.bitPattern, at: offset + BodyLayout.Offset.duration)
                file.storeWord(dateBits(record.profilingStartedAt), at: offset + BodyLayout.Offset.profilingStartedAt)
                file.storeWord(dateBits(record.profilingEndedAt), at: offset + BodyLayout.Offset.profilingEndedAt)
                file.storeWord(dateBits(episode.foregroundObservationEndedAt), at: offset + BodyLayout.Offset.foregroundEndedAt)
                file.storeWord(dateBits(episode.backgroundedAt), at: offset + BodyLayout.Offset.backgroundedAt)
                file.storeWord(dateBits(episode.recoveryObservedAt), at: offset + BodyLayout.Offset.recoveredAt)
            }

            private func dateBits(_ date: Date?) -> UInt64 {
                date?.timeIntervalSince1970.bitPattern ?? BodyLayout.missingDate
            }
        }

        /// Decodes the last published checkpoint after the writer has stopped or its process has ended.
        struct Reader {
            private struct Header {
                let generation: UInt64
                let episodeID: UUID
                let runID: SentryCurrentRun.ID
                let startedAt: Date
                let flags: Flags
            }

            private struct Body {
                let observedAt: Date
                let outcome: SentryAppHangEpisode.Outcome
                let duration: TimeInterval
                let profilingStartedAt: Date?
                let profilingEndedAt: Date?
                let foregroundObservationEndedAt: Date?
                let backgroundedAt: Date?
                let recoveryObservedAt: Date?
            }

            /// Recovery can classify an episode without opening the sample tables.
            func read(from directory: URL, id: SentryHangPersistence.ID) throws -> SentryHangPersistence.Episode? {
                let episode = try SentryHangMappedEpisodeBytes(reading: directory, collectionID: id)
                return try read(from: episode)
            }

            /// Returns `nil` if no checkpoint was published. Rejects invalid fields in the
            /// published slot without consulting the other slot.
            func read(from episode: SentryHangMappedEpisodeBytes) throws -> SentryHangPersistence.Episode? {
                let file = episode.file
                guard let header = try readHeader(from: file) else { return nil }
                let body = try readBody(from: file, at: Episode.recordOffset(header.generation))
                let observation = SentryAppHangEpisode(
                    id: header.episodeID,
                    startedAt: header.startedAt,
                    observedAt: body.observedAt,
                    foregroundObservationEndedAt: body.foregroundObservationEndedAt,
                    backgroundedAt: body.backgroundedAt,
                    duration: .seconds(body.duration),
                    outcome: body.outcome
                )
                let isInferredFatal = header.flags.contains(.inferredFatal)
                guard body.recoveryObservedAt == observation.recoveryObservedAt,
                      !isInferredFatal || observation.outcome == .ongoing else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                return .init(
                    episode: observation,
                    runId: header.runID,
                    crashHandlerEnabled: header.flags.contains(.crashHandlerEnabled),
                    profilingStartedAt: body.profilingStartedAt,
                    profilingEndedAt: body.profilingEndedAt,
                    isInferredFatal: isInferredFatal
                )
            }

            private func readHeader(from file: SentryMappedBytes) throws -> Header? {
                let generation = file.counter(at: HeaderLayout.Offset.generation)
                guard generation != 0 else { return nil }
                let flags = Flags(rawValue: file.counter(at: HeaderLayout.Offset.flags))
                guard flags.isSubset(of: [.crashHandlerEnabled, .inferredFatal]),
                      !flags.contains(.inferredFatal) || flags.contains(.crashHandlerEnabled) else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                guard let startedAt = try readDate(from: file, at: HeaderLayout.Offset.startedAt) else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                return Header(
                    generation: generation, episodeID: file.uuid(at: HeaderLayout.Offset.episodeID),
                    runID: .init(rawValue: file.uuid(at: HeaderLayout.Offset.runID).uuidString),
                    startedAt: startedAt, flags: flags
                )
            }

            private func readBody(from file: SentryMappedBytes, at offset: Int) throws -> Body {
                guard let observedAt = try readDate(from: file, at: offset + BodyLayout.Offset.observedAt) else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                guard let outcome = SentryAppHangEpisode.Outcome(rawValue: file.word(at: offset + BodyLayout.Offset.outcome)) else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                let duration = Double(bitPattern: file.word(at: offset + BodyLayout.Offset.duration))
                guard duration.isFinite, duration >= 0 else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                return try Body(
                    observedAt: observedAt,
                    outcome: outcome,
                    duration: duration,
                    profilingStartedAt: readDate(from: file, at: offset + BodyLayout.Offset.profilingStartedAt),
                    profilingEndedAt: readDate(from: file, at: offset + BodyLayout.Offset.profilingEndedAt),
                    foregroundObservationEndedAt: readDate(from: file, at: offset + BodyLayout.Offset.foregroundEndedAt),
                    backgroundedAt: readDate(from: file, at: offset + BodyLayout.Offset.backgroundedAt),
                    recoveryObservedAt: readDate(from: file, at: offset + BodyLayout.Offset.recoveredAt)
                )
            }

            private func readDate(from file: SentryMappedBytes, at offset: Int) throws -> Date? {
                let bits = file.word(at: offset)
                if bits == BodyLayout.missingDate { return nil }
                let seconds = Double(bitPattern: bits)
                guard seconds.isFinite else { throw SentryHangMappedStorageError.invalidLayout }
                return Date(timeIntervalSince1970: seconds)
            }
        }

        private static func recordOffset(_ generation: UInt64) -> Int {
            HeaderLayout.byteCount + Int(generation & 1) * BodyLayout.byteCount
        }
    }
}
