extension SentryMmapHangPersistence {
    /// On-disk representation of an instruction address and its optional image association.
    enum Frame {
        static let fileLayout = SentryHangFileLayout.Table(
            file: .init(
                fileName: "frames.bin",
                signature: .init(magic: 0x5246_4853, version: 1) // 0x53 0x48 0x46 0x52 = SHFR (Sentry Hang Frames)
            ),
            stride: RecordLayout.byteCount
        )

        /// Frame record (16 bytes). Offsets are relative to the start of the record.
        /// The first record begins after the shared `SentryHangFileLayout.TableHeader`.
        ///
        /// ```text
        /// 0x00                  0x08       0x10
        /// +---------------------+----------+
        /// | Instruction address | Image ID |
        /// | UInt64              | UInt64   |
        /// +---------------------+----------+
        /// ```
        enum RecordLayout {
            static let byteCount = Offset.imageID + SentryMappedBytes.bytesPerWord

            /// Reserved in place of a zero-based image index when the image association is unknown.
            fileprivate static let unknownImage = UInt64.max

            fileprivate enum Offset {
                /// Absolute instruction address in the original process.
                static let address = 0
                /// Zero-based index into the image table, or the unknown-image sentinel.
                static let imageID = address + SentryMappedBytes.bytesPerWord
            }
        }

        /// Appends frames to one collection's frame table.
        struct Writer {
            private let table: SentryHangMappedTable

            init(table: SentryHangMappedTable) {
                self.table = table
            }

            func append(_ frame: SentryHangPersistence.Frame) throws -> SentryHangPersistence.Frame.ID {
                let index = try table.append { file, offset in
                    file.storeWord(frame.instructionAddress, at: offset + RecordLayout.Offset.address)
                    let imageID = frame.imageID.map { UInt64($0.rawValue) } ?? RecordLayout.unknownImage
                    file.storeWord(imageID, at: offset + RecordLayout.Offset.imageID)
                }
                return .init(rawValue: index)
            }
        }

        /// Decodes a frame from a committed slot, translating the unknown-image sentinel to `nil`.
        struct Reader {
            /// The returned image ID, if present, still needs to be validated against the committed image table.
            func read(from file: SentryMappedBytes, at offset: Int) throws -> SentryHangPersistence.Frame {
                let rawImageID = file.word(at: offset + RecordLayout.Offset.imageID)
                let imageID: SentryHangPersistence.Image.ID?
                if rawImageID == RecordLayout.unknownImage {
                    imageID = nil
                } else {
                    guard let index = Int(exactly: rawImageID) else {
                        throw SentryHangMappedStorageError.invalidLayout
                    }
                    imageID = .init(rawValue: index)
                }
                return .init(instructionAddress: file.word(at: offset + RecordLayout.Offset.address), imageID: imageID)
            }
        }
    }
}
