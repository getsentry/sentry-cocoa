@_spi(Private) @testable import Sentry
import _SentryPrivate
import Foundation

@_spi(Private) public class TestDebugImageProvider: SentryDebugImageProvider {
    public var debugImages: [DebugImage]?
    
    public var getDebugImagesFromCacheForFramesInvocations = Invocations<Void>()
    public override func getDebugImagesFromCacheForFrames(frames: [Frame]) -> [DebugImage] {
        getDebugImagesFromCacheForFramesInvocations.record(Void())
        
        return debugImages ?? super.getDebugImagesFromCacheForFrames(frames: frames)
    }
    
    public var getDebugImagesFromCacheForThreadsInvocations = Invocations<Void>()
    public override func getDebugImagesFromCacheForThreads(threads: [SentryThread]) -> [DebugImage] {
        getDebugImagesFromCacheForThreadsInvocations.record(Void())
        return debugImages ?? super.getDebugImagesFromCacheForThreads(threads: threads)
    }
    
    public var getDebugImagesFromCacheInvocations = Invocations<Void>()
    public override func getDebugImagesFromCache() -> [DebugImage] {
        getDebugImagesFromCacheInvocations.record(Void())
        return debugImages ?? super.getDebugImagesFromCache()
    }
}
