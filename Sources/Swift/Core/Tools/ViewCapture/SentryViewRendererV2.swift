// swiftlint:disable missing_docs
#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS) || os(visionOS)

import UIKit

final class SentryViewRendererV2: NSObject, SentryDeferredViewRenderer {
    let enableFastViewRendering: Bool

    init(enableFastViewRendering: Bool) {
        self.enableFastViewRendering = enableFastViewRendering
    }

    func render(view: UIView) -> UIImage {
        let scale = scale(of: view)
        if enableFastViewRendering {
            return SentryGraphicsImageRenderer(size: view.bounds.size, scale: scale).image { context in
                view.layer.render(in: context.cgContext)
            }
        }
        return hierarchyRenderer(size: view.bounds.size, scale: scale).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }

    /// Only `drawHierarchy` captures are deferred. They draw a snapshot, which doesn't change when the view does.
    func renderDeferred(view: UIView) -> () -> UIImage {
        if enableFastViewRendering {
            let image = render(view: view)
            return { image }
        }
        return hierarchyRenderer(size: view.bounds.size, scale: scale(of: view)).deferredImage { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }

    private func scale(of view: UIView) -> CGFloat {
        #if os(visionOS)
        return view.traitCollection.displayScale > 0 ? view.traitCollection.displayScale : 1
        #else
        return (view as? UIWindow ?? view.window)?.screen.scale ?? 1
        #endif
    }

    /// `drawHierarchy` converts every pixel of its snapshot to the color space of the bitmap,
    /// which takes longer than creating the snapshot. The snapshot uses extended sRGB,
    /// which 8-bit bitmaps don't support, and converting it to Display P3 is faster than to device RGB.
    /// The mask renderer converts the result to device RGB.
    private func hierarchyRenderer(size: CGSize, scale: CGFloat) -> SentryGraphicsImageRenderer {
        guard let displayP3 = CGColorSpace(name: CGColorSpace.displayP3) else {
            return SentryGraphicsImageRenderer(size: size, scale: scale)
        }
        return SentryGraphicsImageRenderer(
            size: size,
            scale: scale,
            colorSpace: displayP3,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
    }
}

#endif // os(iOS) || os(tvOS)
#endif // canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
// swiftlint:enable missing_docs
