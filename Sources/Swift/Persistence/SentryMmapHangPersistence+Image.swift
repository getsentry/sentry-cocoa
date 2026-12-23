extension SentryMmapHangPersistence {
    /// On-disk representation of a loaded image. Its path lives separately in `strings.bin`.
    enum Image {
        static let fileLayout = SentryHangFileLayout.Table(
            file: .init(
                fileName: "images.bin",
                signature: .init(magic: 0x4D49_4853, version: 1) // 0x53 0x48 0x49 0x4D = SHIM (Sentry Hang Images)
            ),
            stride: RecordLayout.byteCount
        )

        /// Image record (64 bytes). Offsets are relative to the start of the record.
        /// The first record begins after the shared `SentryHangFileLayout.TableHeader`.
        ///
        /// ```text
        /// 0x00    0x01       0x08          0x10          0x18           0x20
        /// +-------+----------+-------------+-------------+--------------+
        /// | Flags | Reserved | Path offset | Path length | Load address |
        /// | UInt8 | 7 bytes  | UInt64      | UInt64      | UInt64       |
        /// +-------+----------+-------------+-------------+--------------+
        ///
        /// 0x20         0x28                     0x30           0x40
        /// +------------+------------------------+--------------+
        /// | Image size | Preferred load address | Debug UUID   |
        /// | UInt64     | UInt64                 | 16 raw bytes |
        /// +------------+------------------------+--------------+
        /// ```
        enum RecordLayout {
            static let byteCount = Offset.debugUUID + SentryMappedBytes.bytesPerUuid

            fileprivate enum Offset {
                /// Optional field presence and in-app classification. Seven reserved bytes keep
                /// the subsequent fields naturally aligned.
                static let flags = 0
                /// Start of the path relative to the string data, excluding the string table header.
                static let pathOffset = flags + SentryMappedBytes.bytesPerWord
                /// Length of the complete path in UTF-8 bytes, without a terminator.
                static let pathLength = pathOffset + SentryMappedBytes.bytesPerWord
                /// Actual load address in the process that produced the samples.
                static let loadAddress = pathLength + SentryMappedBytes.bytesPerWord
                /// Size of the loaded image in bytes.
                static let size = loadAddress + SentryMappedBytes.bytesPerWord
                /// Preferred virtual address from the binary, valid only when its flag is set.
                static let preferredLoadAddress = size + SentryMappedBytes.bytesPerWord
                /// The 16 raw debug UUID bytes, valid only when their flag is set.
                static let debugUUID = preferredLoadAddress + SentryMappedBytes.bytesPerWord
            }
        }

        private struct Flags: OptionSet {
            let rawValue: UInt8

            /// Marks the debug UUID bytes as present.
            static let hasDebugUUID = Self(rawValue: 1)

            /// Distinguishes an absent preferred address from a real address of zero.
            static let hasPreferredLoadAddress = Self(rawValue: 2)

            /// Distinguish an unknown classification from an image known to be outside the app.
            static let hasInApp = Self(rawValue: 4)
            static let inApp = Self(rawValue: 8)

            static let known: Self = [.hasDebugUUID, .hasPreferredLoadAddress, .hasInApp, .inApp]
        }

        /// Appends image records and their paths to one collection's tables.
        struct Writer {
            private let imagesTable: SentryHangMappedTable
            private let stringsWriter: Strings.Writer

            init(imagesTable: SentryHangMappedTable, stringsTable: SentryHangMappedTable) {
                self.imagesTable = imagesTable
                self.stringsWriter = Strings.Writer(table: stringsTable)
            }

            /// If either table is full, the image is not published.
            func append(_ image: SentryHangPersistence.Image) throws -> SentryHangPersistence.Image.ID {
                let index = try imagesTable.append { [self] file, offset in
                    // Commit the complete path only after reserving the image slot, but before publishing it.
                    let pathRange = try stringsWriter.append(image.path)
                    write(image: image, pathRange: pathRange, to: file, at: offset)
                }
                return .init(rawValue: index)
            }

            /// `pathRange` is relative to the start of the committed string data.
            private func write(image: SentryHangPersistence.Image, pathRange: Range<Int>, to file: SentryMappedBytes, at offset: Int) {
                file.storeWord(UInt64(pathRange.lowerBound), at: offset + RecordLayout.Offset.pathOffset)
                file.storeWord(UInt64(pathRange.count), at: offset + RecordLayout.Offset.pathLength)
                file.storeWord(image.loadAddress, at: offset + RecordLayout.Offset.loadAddress)
                file.storeWord(image.size, at: offset + RecordLayout.Offset.size)
                var flags: Flags = []
                if let preferredLoadAddress = image.preferredLoadAddress {
                    file.storeWord(preferredLoadAddress, at: offset + RecordLayout.Offset.preferredLoadAddress)
                    flags.insert(.hasPreferredLoadAddress)
                }
                if let debugUUID = image.debugUUID {
                    file.storeUUID(debugUUID, at: offset + RecordLayout.Offset.debugUUID)
                    flags.insert(.hasDebugUUID)
                }
                if let inApp = image.inApp {
                    flags.insert(.hasInApp)
                    if inApp { flags.insert(.inApp) }
                }
                file.storeByte(flags.rawValue, at: offset + RecordLayout.Offset.flags)
            }
        }

        /// Decodes a committed image slot and resolves its path from the committed string bytes.
        struct Reader {
            /// Rejects unknown presence flags and invalid UTF-8 rather than guessing how to decode the record.
            func read(from file: SentryMappedBytes, at offset: Int, strings: SentryHangMappedTable) throws -> SentryHangPersistence.Image {
                let flags = Flags(rawValue: file.byte(at: offset + RecordLayout.Offset.flags))
                guard flags.isSubset(of: .known) else { throw SentryHangMappedStorageError.invalidLayout }
                guard !flags.contains(.inApp) || flags.contains(.hasInApp) else { throw SentryHangMappedStorageError.invalidLayout }
                let reference = pathReference(from: file, at: offset)
                let path = try Strings.Reader().read(from: strings, at: reference.offset, length: reference.length)
                return .init(
                    path: path,
                    debugUUID: flags.contains(.hasDebugUUID) ? file.uuid(at: offset + RecordLayout.Offset.debugUUID) : nil,
                    loadAddress: file.word(at: offset + RecordLayout.Offset.loadAddress),
                    size: file.word(at: offset + RecordLayout.Offset.size),
                    preferredLoadAddress: flags.contains(.hasPreferredLoadAddress) ? file.word(at: offset + RecordLayout.Offset.preferredLoadAddress) : nil,
                    inApp: flags.contains(.hasInApp) ? flags.contains(.inApp) : nil
                )
            }

            /// Validates the path reference without decoding its bytes, so recovery can check the order of paths.
            func pathRange(from file: SentryMappedBytes, at offset: Int, committedStringBytes: Int) throws -> Range<Int> {
                let reference = pathReference(from: file, at: offset)
                return try Strings.Reader().validatedRange(at: reference.offset, length: reference.length, committedByteCount: committedStringBytes)
            }

            private func pathReference(from file: SentryMappedBytes, at offset: Int) -> (offset: UInt64, length: UInt64) {
                (file.word(at: offset + RecordLayout.Offset.pathOffset), file.word(at: offset + RecordLayout.Offset.pathLength))
            }
        }
    }
}
