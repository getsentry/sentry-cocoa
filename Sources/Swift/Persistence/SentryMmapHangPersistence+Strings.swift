import Foundation

extension SentryMmapHangPersistence {
    /// `strings.bin` stores consecutive UTF-8 paths without terminators. Its table capacity and
    /// committed count are measured in bytes. Image records store offsets into the data after the header.
    enum Strings {
        static let fileLayout = SentryHangFileLayout.File(
            fileName: "strings.bin",
            signature: .init(magic: 0x5453_4853, version: 1) // 0x53 0x48 0x53 0x54 = SHST (Sentry Hang Strings)
        )

        static let tableLayout = SentryHangFileLayout.Table(file: fileLayout, stride: 1)

        /// Appends a complete path and publishes its bytes before an image can reference them.
        struct Writer {
            private let table: SentryHangMappedTable

            init(table: SentryHangMappedTable) {
                self.table = table
            }

            /// Returns the committed byte range relative to the start of the string data. If the
            /// complete string does not fit, the committed count remains unchanged.
            func append(_ string: String) throws -> Range<Int> {
                let start = table.count
                let length = string.utf8.count
                guard length <= table.capacity - start else { throw SentryHangPersistence.WriteError.capacityExceeded }
                let range = start..<(start + length)

                var string = string
                string.withUTF8 { bytes in
                    table.file.storeBytes(UnsafeRawBufferPointer(bytes), at: table.offset(atValidatedIndex: start))
                }
                table.publishCount(range.upperBound)
                return range
            }
        }

        /// Resolves offsets into the committed portion of the string table.
        struct Reader {
            /// Rejects invalid ranges and malformed UTF-8 instead of replacing undecodable bytes.
            func read(from table: SentryHangMappedTable, at offset: UInt64, length: UInt64) throws -> String {
                let range = try validatedRange(at: offset, length: length, committedByteCount: table.count)
                let fileOffset = table.offset(atValidatedIndex: range.lowerBound)
                let string = table.file.withBytes(at: fileOffset, count: range.count) {
                    String(bytes: $0, encoding: .utf8)
                }
                guard let string else { throw SentryHangMappedStorageError.invalidLayout }
                return string
            }

            /// Checks a reference without decoding it. An empty string may start at the committed end.
            func validatedRange(at offset: UInt64, length: UInt64, committedByteCount: Int) throws -> Range<Int> {
                guard let start = Int(exactly: offset), start <= committedByteCount,
                      let length = Int(exactly: length), length <= committedByteCount - start else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                return start..<(start + length)
            }
        }
    }
}
