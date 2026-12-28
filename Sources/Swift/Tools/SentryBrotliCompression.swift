internal import Compression
import Foundation

enum SentryBrotliCompressionError: Error {
    case streamInitFailed
    case encodingFailed
}

/// Compresses data with the Brotli encoder of Apple's Compression framework.
///
/// The framework only implements Brotli level 2, so there is no compression level to choose. The
/// output is a standard RFC 7932 stream, which servers accept as `Content-Encoding: br`.
enum SentryBrotliCompression {

    private static let outputBufferSize = 64 * 1_024

    static func compress(_ data: Data) throws -> Data {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }

        guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_BROTLI) == COMPRESSION_STATUS_OK else {
            throw SentryBrotliCompressionError.streamInitFailed
        }
        defer { compression_stream_destroy(stream) }

        let outputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: outputBufferSize)
        defer { outputBuffer.deallocate() }

        var compressed = Data()
        try data.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            // Empty data has no base address, but the stream needs a valid pointer even when it
            // reads zero bytes from it.
            stream.pointee.src_ptr = source.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(outputBuffer)
            stream.pointee.src_size = source.count

            // The whole input is available, so every call finalizes. The loop only exists to drain
            // the output, which can be larger than the input for incompressible data.
            var status = COMPRESSION_STATUS_OK
            while status == COMPRESSION_STATUS_OK {
                stream.pointee.dst_ptr = outputBuffer
                stream.pointee.dst_size = outputBufferSize

                status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                guard status != COMPRESSION_STATUS_ERROR else {
                    throw SentryBrotliCompressionError.encodingFailed
                }
                compressed.append(outputBuffer, count: outputBufferSize - stream.pointee.dst_size)
            }
        }
        return compressed
    }
}
