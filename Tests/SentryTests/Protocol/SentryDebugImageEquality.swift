@_spi(Private) @testable import Sentry
import Foundation

extension DebugImage {
    open override func isEqual(_ object: Any?) -> Bool {
        if  let other = object as? DebugImage {
            return debugID == other.debugID &&
                type == other.type &&
                codeFile == other.codeFile &&
                imageSize == other.imageSize &&
                imageAddress == other.imageAddress &&
                imageVmAddress == other.imageVmAddress
        } else {
            return false
        }
    }
    
    override open var description: String {
        "\(self.serialize())"
    }
}
