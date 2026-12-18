import Foundation

extension SentryMmapHangPersistence {
    /// Collection metadata that can be used after the metadata file has been unmapped.
    struct Metadata {
        /// Recovery checks this file before opening the record tables. Its signature is
        /// published only after those tables have been initialized.
        static let fileLayout = SentryHangFileLayout.File(
            fileName: "metadata.bin",
            signature: .init(magic: 0x444D_4853, version: 1) // 0x53 0x48 0x4D 0x44 = SHMD (Sentry Hang Metadata)
        )

        let createdAt: Date

        /// The reported SDK version, or an empty string if it was omitted.
        let sdkVersion: String

        /// Metadata file (160 bytes). Offsets are relative to the start of the file.
        ///
        /// ```text
        /// 0x00            0x08            0x18                 0x20                              0xA0
        /// +---------------+---------------+--------------------+---------------------------------+
        /// | Signature     | Collection ID | Creation time      | SDK version                     |
        /// | atomic UInt64 | 16 raw bytes  | Double bit pattern | 128 bytes, NUL-terminated UTF-8 |
        /// +---------------+---------------+--------------------+---------------------------------+
        /// ```
        private enum Layout {
            /// Maximum length of supported SDK version
            ///
            /// `999.999.999[-[a-zA-Z]{16}.999]` takes at most 32 UTF-8 bytes
            /// We pick a higher value for future-proofing additions such as `+<commit>` suffix.
            /// Semantic versioning does not define any upper limit.
            static let sdkVersionFieldBytes = 128
            static let maximumSDKVersionBytes = sdkVersionFieldBytes - 1

            /// Size of the v1 metadata file, including the NUL terminator and reserved padding.
            static let byteCount = Offset.sdkVersion + sdkVersionFieldBytes

            enum Offset {
                /// Atomic format identifier. Its position must stay fixed so readers can select a layout.
                static let signature = 0
                /// The 16 raw UUID bytes that identify the collection and match its directory name.
                static let collectionID = signature + SentryMappedBytes.bytesPerWord
                /// A `Double` bit pattern for creation time in Unix seconds, not the start of the hang.
                static let createdAt = collectionID + SentryMappedBytes.bytesPerUuid
                /// NUL-terminated UTF-8 diagnostic data, not used to select the file format.
                static let sdkVersion = createdAt + SentryMappedBytes.bytesPerWord
            }
        }

        /// Creates `metadata.bin` after the collection's record tables have been initialized.
        struct Writer {
            /// Returns the metadata actually written, with the SDK version truncated to fit if needed.
            func write(id: SentryHangPersistence.ID, createdAt: Date, sdkVersion: String, to directory: URL) throws -> Metadata {
                var storedVersion = versionForStorage(sdkVersion)
                let file = try SentryMappedBytes(
                    creating: directory.appendingPathComponent(Metadata.fileLayout.fileName),
                    byteCount: Layout.byteCount
                )
                file.storeUUID(id.rawValue, at: Layout.Offset.collectionID)
                file.storeWord(createdAt.timeIntervalSince1970.bitPattern, at: Layout.Offset.createdAt)
                storedVersion.withUTF8 { bytes in
                    file.storeBytes(UnsafeRawBufferPointer(bytes), at: Layout.Offset.sdkVersion)
                    file.storeByte(0, at: Layout.Offset.sdkVersion + bytes.count)
                }
                // Publish the signature last. The directory can exist before initialization is complete.
                file.publishCounter(Metadata.fileLayout.signature.word, at: Layout.Offset.signature)
                return Metadata(createdAt: createdAt, sdkVersion: storedVersion)
            }

            private func versionForStorage(_ version: String) -> String {
                let bytes = version.utf8
                // Hybrid SDKs can override this string. Omit a version with an embedded NUL
                // rather than storing a different value from the one the reader would recover.
                guard !bytes.contains(0) else { return "" }
                guard bytes.count > Layout.maximumSDKVersionBytes else { return version }

                // The input is valid UTF-8. Only a partial final scalar can make the prefix invalid.
                var prefix = bytes.prefix(Layout.maximumSDKVersionBytes)
                while !prefix.isEmpty {
                    if let storedVersion = String(bytes: prefix, encoding: .utf8) {
                        return storedVersion
                    }
                    prefix = prefix.dropLast()
                }
                return ""
            }
        }

        /// Validates the metadata before recovery opens the record tables.
        struct Reader {
            /// Checks that the file belongs to `id` and reads the SDK version up to the first NUL
            /// within the fixed-size field. The version is diagnostic and does not select the decoder.
            func read(from directory: URL, id: SentryHangPersistence.ID) throws -> Metadata {
                let file = try SentryMappedBytes(
                    reading: directory.appendingPathComponent(Metadata.fileLayout.fileName),
                    minimumByteCount: Layout.byteCount,
                    maximumByteCount: Layout.byteCount
                )
                guard file.counter(at: Layout.Offset.signature) == Metadata.fileLayout.signature.word else {
                    throw SentryHangMappedStorageError.unsupportedVersion
                }
                let createdAt = Double(bitPattern: file.word(at: Layout.Offset.createdAt))
                guard file.uuid(at: Layout.Offset.collectionID) == id.rawValue, createdAt.isFinite else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                let sdkVersion = file.withBytes(at: Layout.Offset.sdkVersion, count: Layout.sdkVersionFieldBytes) { bytes -> String? in
                    guard let end = bytes.firstIndex(of: 0) else { return nil }
                    return String(bytes: bytes[..<end], encoding: .utf8)
                }
                guard let sdkVersion else { throw SentryHangMappedStorageError.invalidLayout }
                return Metadata(createdAt: Date(timeIntervalSince1970: createdAt), sdkVersion: sdkVersion)
            }
        }
    }
}
