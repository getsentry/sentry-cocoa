enum SentryHangMappedStorageError: Error, Equatable {
    case invalidCapacity
    case invalidLayout
    case unsupportedVersion
    case missingCollection
}
