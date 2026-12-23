extension SentryMmapHangPersistence {
    /// On-disk representation of a call-tree node and the count of stacks ending there.
    enum Node {
        static let fileLayout = SentryHangFileLayout.Table(
            file: .init(
                fileName: "nodes.bin",
                signature: .init(magic: 0x444E_4853, version: 1) // 0x53 0x48 0x4E 0x44 = SHND (Sentry Hang Nodes)
            ),
            stride: RecordLayout.byteCount
        )

        /// Node record (32 bytes). Offsets are relative to the start of the record.
        /// The first record begins after the shared `SentryHangFileLayout.TableHeader`.
        ///
        /// ```text
        /// 0x00       0x08          0x09       0x10        0x18            0x20
        /// +----------+-------------+----------+-----------+---------------+
        /// | Frame ID | Parent kind | Reserved | Parent ID | Sample count  |
        /// | UInt64   | UInt8       | 7 bytes  | UInt64    | atomic UInt64 |
        /// +----------+-------------+----------+-----------+---------------+
        /// ```
        enum RecordLayout {
            static let byteCount = Offset.sampleCount + SentryMappedBytes.bytesPerWord

            fileprivate enum Offset {
                /// Zero-based index into the shared frame table.
                static let frameID = 0
                /// Discriminator for interpreting the parent ID field. Seven reserved bytes keep
                /// the subsequent fields naturally aligned.
                static let parentKind = frameID + SentryMappedBytes.bytesPerWord
                /// A thread ID for a root, or a zero-based parent node index for a descendant.
                static let parentID = parentKind + SentryMappedBytes.bytesPerWord
                /// Atomic count of complete stacks ending at this node, excluding descendants' counts.
                static let sampleCount = parentID + SentryMappedBytes.bytesPerWord
            }
        }

        private enum ParentKind: UInt8 {
            /// The node has no parent. Its parent ID field carries the source thread ID.
            case root = 0
            /// The parent ID field carries the index of a preceding node in the same thread's call tree.
            case descendant = 1
        }

        /// Appends nodes and updates committed sample counts in one collection's node table.
        struct Writer {
            private let table: SentryHangMappedTable

            init(table: SentryHangMappedTable) {
                self.table = table
            }

            /// A new node has a zero count until a complete observation ends there.
            func append(_ identity: SentryHangPersistence.Node.Identity) throws -> SentryHangPersistence.Node.ID {
                let index = try table.append { file, offset in
                    file.storeWord(UInt64(identity.frameID.rawValue), at: offset + RecordLayout.Offset.frameID)
                    switch identity.parent {
                    case .root(let threadID):
                        file.storeByte(ParentKind.root.rawValue, at: offset + RecordLayout.Offset.parentKind)
                        file.storeWord(threadID, at: offset + RecordLayout.Offset.parentID)
                    case .node(let parentID):
                        file.storeByte(ParentKind.descendant.rawValue, at: offset + RecordLayout.Offset.parentKind)
                        file.storeWord(UInt64(parentID.rawValue), at: offset + RecordLayout.Offset.parentID)
                    }
                    file.publishCounter(0, at: offset + RecordLayout.Offset.sampleCount)
                }
                return .init(rawValue: index)
            }

            /// Increments the exclusive sample count at a committed slot. The caller must serialize
            /// updates because the read and publish are separate atomic operations.
            func recordSample(endingAt id: SentryHangPersistence.Node.ID) throws {
                let offset = try table.committedOffset(at: id.rawValue)
                let file = table.file
                let countOffset = offset + RecordLayout.Offset.sampleCount
                let (nextCount, overflowed) = file.counter(at: countOffset).addingReportingOverflow(1)
                guard !overflowed else { throw SentryHangPersistence.WriteError.capacityExceeded }
                // The manager serializes writers. The aligned release store publishes the whole count
                // without exposing a torn value or implying any order of writeback across the files.
                file.publishCounter(nextCount, at: countOffset)
            }
        }

        /// Decodes a committed node slot, including how its parent ID should be interpreted.
        struct Reader {
            /// The caller validates that the frame is committed and that a parent node precedes this one.
            func read(from file: SentryMappedBytes, at offset: Int) throws -> SentryHangPersistence.Node {
                guard let frameIndex = Int(exactly: file.word(at: offset + RecordLayout.Offset.frameID)),
                      let parentKind = ParentKind(rawValue: file.byte(at: offset + RecordLayout.Offset.parentKind)) else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                let parentID = file.word(at: offset + RecordLayout.Offset.parentID)
                let parent: SentryHangPersistence.Node.Parent
                switch parentKind {
                case .root:
                    parent = .root(threadID: parentID)
                case .descendant:
                    guard let index = Int(exactly: parentID) else { throw SentryHangMappedStorageError.invalidLayout }
                    parent = .node(.init(rawValue: index))
                }
                return .init(
                    identity: .init(parent: parent, frameID: .init(rawValue: frameIndex)),
                    exclusiveSampleCount: file.counter(at: offset + RecordLayout.Offset.sampleCount)
                )
            }
        }
    }
}
