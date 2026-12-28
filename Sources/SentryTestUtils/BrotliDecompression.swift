import Compression
import Foundation

/// Decompresses a Brotli stream, such as an envelope request body sent with `Content-Encoding: br`.
///
/// - Returns: The decompressed data, or `nil` if `data` is not a complete Brotli stream.
public func sentry_brotliDecompressedData(_ data: Data) -> Data? {
    let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    defer { stream.deallocate() }

    guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_BROTLI) == COMPRESSION_STATUS_OK else {
        return nil
    }
    defer { compression_stream_destroy(stream) }

    let outputBufferSize = 64 * 1_024
    let outputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: outputBufferSize)
    defer { outputBuffer.deallocate() }

    var decompressed = Data()
    let status: compression_status = data.withUnsafeBytes { source in
        stream.pointee.src_ptr = source.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(outputBuffer)
        stream.pointee.src_size = source.count

        var status = COMPRESSION_STATUS_OK
        while status == COMPRESSION_STATUS_OK {
            stream.pointee.dst_ptr = outputBuffer
            stream.pointee.dst_size = outputBufferSize

            status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            let produced = outputBufferSize - stream.pointee.dst_size
            decompressed.append(outputBuffer, count: produced)

            // A truncated stream keeps returning OK without consuming or producing anything.
            if status == COMPRESSION_STATUS_OK && produced == 0 && stream.pointee.src_size == 0 {
                return COMPRESSION_STATUS_ERROR
            }
        }
        return status
    }

    return status == COMPRESSION_STATUS_END ? decompressed : nil
}
