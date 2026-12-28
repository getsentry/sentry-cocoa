// Format v1 offsets are explicit rather than derived from Swift struct layout. Record
// sizes and header sizes keep the counters naturally aligned in every slot. Fields are
// little-endian, and each signature is a four-byte ASCII magic followed by a UInt32 format version.
enum SentryHangFileLayout {
    struct Signature {
        /// Four ASCII bytes packed as a little-endian `UInt32`.
        let magic: UInt32
        let version: UInt32

        /// The magic occupies the first four bytes when the word is stored little-endian.
        var word: UInt64 { UInt64(magic) | (UInt64(version) << 32) }
    }

    struct File {
        let fileName: String
        let signature: Signature
    }

    struct Table {
        let file: File
        let stride: Int
    }

    /// Header for each fixed-capacity table in format v1. The signature, record stride, capacity,
    /// and independently published committed count are little-endian UInt64s, followed by a UUID.
    enum TableHeader {
        /// Size of the preamble. The first record or string byte begins immediately after it.
        static let byteCount = Offset.collectionID + SentryMappedBytes.bytesPerUuid

        enum Offset {
            /// Format tag that prevents opening one table as another or decoding an unknown version.
            static let signature = 0
            /// Distance in bytes between consecutive entries, including any padding.
            static let stride = signature + SentryMappedBytes.bytesPerWord
            /// Reserved number of entries, including those not yet written.
            static let capacity = stride + SentryMappedBytes.bytesPerWord
            /// Atomic number of entries visible to readers. Trailing entries are ignored.
            static let committedCount = capacity + SentryMappedBytes.bytesPerWord
            /// The 16 raw UUID bytes that tie the table to its collection.
            static let collectionID = committedCount + SentryMappedBytes.bytesPerWord
        }
    }
}
