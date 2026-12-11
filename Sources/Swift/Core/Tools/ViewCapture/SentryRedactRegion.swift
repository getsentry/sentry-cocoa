#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS) || os(visionOS)
import Foundation
import ObjectiveC.NSObjCRuntime
import UIKit

struct SentryRedactRegion: Equatable {
    let size: CGSize
    let transform: CGAffineTransform
    let type: SentryRedactRegionType
    let color: UIColor?
    /// Label for debugging only. Use the class name, not `description` or `debugDescription`:
    /// regions are built on the main thread for every frame, and custom overrides can be expensive.
    let name: String

    init(size: CGSize, transform: CGAffineTransform, type: SentryRedactRegionType, color: UIColor? = nil, name: String) {
        self.size = size
        self.transform = transform
        self.type = type
        self.color = color
        self.name = name
    }

    func canReplace(as other: SentryRedactRegion) -> Bool {
        size == other.size && transform == other.transform && type == other.type
    }
}
#endif
#endif
