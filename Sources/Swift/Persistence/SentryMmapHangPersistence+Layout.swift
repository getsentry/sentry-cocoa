extension SentryMmapHangPersistence {
    // Format v1 offsets are explicit rather than derived from Swift struct layout. Record
    // sizes and header sizes keep the counters naturally aligned in every slot.
    enum Metadata {
        /// The file recovery checks before opening the record tables.
        static let name = "metadata.bin"
        /// Exact size of the v1 metadata file, including its creation time.
        static let byteCount = 32
        /// The format identifier, published only after the collection files have been initialized.
        static let version: UInt64 = 1

        enum Offset {
            /// Atomic format identifier. Its position must stay fixed so readers can select a layout.
            static let version = 0
            /// The 16 raw UUID bytes that identify the collection and match its directory name.
            static let collectionID = 8
            /// A `Double` bit pattern for creation time in Unix seconds, not the start of the hang.
            static let createdAt = 24
        }
    }

    enum ImageRecord {
        /// Marks the debug UUID bytes as present.
        static let hasDebugUUID: UInt64 = 1
        /// Distinguishes an absent preferred address from a real address of zero.
        static let hasPreferredLoadAddress: UInt64 = 2

        enum Offset {
            /// Start of the path relative to the string data, excluding the string table header.
            static let pathOffset = 0
            /// Length of the complete path in UTF-8 bytes, without a terminator.
            static let pathLength = 8
            /// Actual load address in the process that produced the samples.
            static let loadAddress = 16
            /// Size of the loaded image in bytes.
            static let size = 24
            /// Preferred virtual address from the binary, valid only when its flag is set.
            static let preferredLoadAddress = 32
            /// Bitmask indicating which optional fields are present.
            static let flags = 40
            /// The 16 raw debug UUID bytes, valid only when their flag is set.
            static let debugUUID = 48
        }
    }

    enum FrameRecord {
        /// Reserved in place of a zero-based image index when the image association is unknown.
        static let unknownImage = UInt64.max

        enum Offset {
            /// Absolute instruction address in the original process.
            static let address = 0
            /// Zero-based index into the image table, or the unknown-image sentinel.
            static let imageID = 8
        }
    }

    enum NodeRecord {
        /// The node has no parent. Its parent ID field carries the source thread ID.
        static let root: UInt64 = 0
        /// The parent ID field carries the index of another node in the same thread's call tree.
        static let descendant: UInt64 = 1

        enum Offset {
            /// Zero-based index into the shared frame table.
            static let frameID = 0
            /// Discriminator for interpreting the parent ID field.
            static let parentKind = 8
            /// A thread ID for a root, or a zero-based parent node index for a descendant.
            static let parentID = 16
            /// Atomic count of complete stacks ending at this node, excluding descendants' counts.
            static let sampleCount = 24
        }
    }
}
