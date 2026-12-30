#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS) || os(visionOS)

import UIKit

/**
 * Class similar to the ``UIKit/UIGraphicsImageRenderer`` class, but optimized for Sentry.
 *
 * We introduced this class, because the ``UIGraphicsImageRenderer`` caused performance issues due to internal caching mechanisms mentioned in the
 * [Apple Developer Documentation](https://developer.apple.com/documentation/uikit/uigraphicsimagerenderer) in the last paragraph of
 * the section _Overview_:
 *
 * > An image renderer keeps a cache of Core Graphics contexts, so reusing the same renderer can be more efficient than creating new renderers.
 *
 * During testing we noticed a significant performance improvement by creating the bitmap context directly using ``CoreGraphics/CGContext``.
 */
final class SentryGraphicsImageRenderer {
    struct Context {
        let cgContext: CGContext
        let scale: CGFloat

        /// Converts the current context into an image.
        ///
        /// - Returns: The image representation of the current context.
        /// - Remark: To reduce error-handling and potential issues, the image is always returned but can be empty.
        var currentImage: UIImage {
            guard let cgImage = cgContext.makeImage() else {
                SentrySDKLog.fatal("Unable to create image from graphics context")
                return UIImage()
            }
            return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        }
    }

    let size: CGSize
    let scale: CGFloat
    private let colorSpace: CGColorSpace
    private let bitmapInfo: UInt32

    init(
        size: CGSize,
        scale: CGFloat,
        colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
        self.size = size
        self.scale = scale
        self.colorSpace = colorSpace
        self.bitmapInfo = bitmapInfo
    }

    func image(actions: (Context) -> Void) -> UIImage {
        let pixelsPerRow = Int(size.width * scale)
        let pixelsPerColumn = Int(size.height * scale)
        let bytesPerPixel = 4 // 4 bytes for RGBA
        let bytesPerRow = bytesPerPixel * pixelsPerRow
        let bitsPerComponent = 8 // 8 bits for each of RGB component

        let byteCount = pixelsPerColumn * bytesPerRow
        guard byteCount > 0, let rawData = calloc(byteCount, MemoryLayout<UInt8>.size) else {
            SentrySDKLog.error("Unable to allocate memory for image data")
            return UIImage()
        }
        defer {
            free(rawData) // Release the memory when done
        }

        guard let context = CGContext(
            data: rawData,
            width: pixelsPerRow,
            height: pixelsPerColumn,
            bitsPerComponent: bitsPerComponent,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            SentrySDKLog.error("Unable to create context")
            return UIImage()
        }

        // UIKit coordinate system is flipped, so we need to shift and scale the context
        // to match the CoreGraphics coordinate system.
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -1 * scale)

        // Pushing context will make the context the current main context
        // and all the drawing operations will be performed on this context.
        // This is necessary for the view to be drawn on the context.
        // After drawing the view, we need to pop the context to make the original
        // context the current main context.
        UIGraphicsPushContext(context)
        let rendererContext = Context(cgContext: context, scale: scale)
        actions(rendererContext)
        UIGraphicsPopContext()

        return rendererContext.currentImage
    }

    /// Records the drawing actions and creates the pixels when the returned closure is called, which can happen on any thread.
    ///
    /// The pixels are created right away on OS versions without adaptive bitmap contexts.
    func deferredImage(actions: (Context) -> Void) -> () -> UIImage {
        #if compiler(>=6.2)
        if #available(iOS 26.0, tvOS 26.0, visionOS 26.0, *), let context = makeRecordingContext() {
            context.translateBy(x: 0, y: size.height * scale)
            context.scaleBy(x: scale, y: -1 * scale)

            let rendererContext = Context(cgContext: context, scale: scale)
            UIGraphicsPushContext(context)
            actions(rendererContext)
            UIGraphicsPopContext()

            return { rendererContext.currentImage }
        }
        #endif // compiler(>=6.2)

        let image = image(actions: actions)
        return { image }
    }

    #if compiler(>=6.2)
    /// An adaptive context chooses its bitmap format based on the content, so it keeps the drawing commands
    /// until an image is requested. By default it chooses 16-bit floats for view snapshots, which use twice the
    /// memory and take longer to convert than 8-bit BGRA.
    @available(iOS 26.0, tvOS 26.0, visionOS 26.0, *)
    private func makeRecordingContext() -> CGContext? {
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard width > 0, height > 0 else { return nil }

        return CGContext(width: width, height: height, onResolve: { [colorSpace] _, parameters in
            parameters.component = .integer8Bit
            parameters.layout = .bgra
            parameters.format = .packed
            parameters.hasPremultipliedAlpha = true
            parameters.bytesPerPixel = 4
            parameters.alignedBytesPerRow = width * 4
            parameters.colorSpace = colorSpace
            return false // The parameters were modified.
        })
    }
    #endif // compiler(>=6.2)
}

#endif // os(iOS) || os(tvOS)
#endif // canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
