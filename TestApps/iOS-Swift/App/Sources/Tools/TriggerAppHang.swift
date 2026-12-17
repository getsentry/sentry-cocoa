import Foundation
import UIKit

/// Triggers a non-fully blocking app hang by blocking the app for 0.5 seconds,
/// then allowing it to draw one or two frames, and blocking it again. While the app
/// is not fully blocked because it renders a few frames, it still seems blocked to the
/// user and should be considered an app hang. We have to pick a low timer interval
/// for the Thread.sleep on the background thread, because otherwise the app renders
/// too many frames and is able to still handle user input, such as navigating to a
/// different screen.
func triggerNonFullyBlockingAppHang() {
    
    DispatchQueue.global().async {
        for _ in 0...10 {
            Thread.sleep(forTimeInterval: 0.0001)
            DispatchQueue.main.sync {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
    }
}

/// Blocks the main thread for the selected V3 sample scenario.
func triggerFullyBlockingAppHangThreadSleeping() {
    let arguments = ProcessInfo.processInfo.arguments
    if arguments.contains("--io.sentry.app-hangs.terminate") {
        // Terminate while active without creating an independent crash report. The next launch
        // can then exercise inference rather than the ordinary crash-reporting path.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            kill(getpid(), SIGKILL)
        }
        Thread.sleep(forTimeInterval: 12)
    } else if arguments.contains("--io.sentry.app-hangs.sample-only") {
        Thread.sleep(forTimeInterval: 0.5)
    } else if arguments.contains("--io.sentry.app-hangs.sampling-limit") {
        Thread.sleep(forTimeInterval: 12)
    } else {
        Thread.sleep(forTimeInterval: 5)
    }
}

// Blocks the main thread for 5 seconds while decoding an image in a loop.
func triggerFullyBlockingAppHangWithImageDecoding() {

    let currentTime = Date()
    let timeToFinishUpdatingUI = currentTime.addingTimeInterval(5)

    while timeToFinishUpdatingUI > Date() {

        if let path = Bundle.main.path(forResource: "Tongariro", ofType: "jpg"),
           let imageData = FileManager.default.contents(atPath: path) {

            if let image = UIImage(data: imageData) {
                image.preparingForDisplay()
            }
        }
    }
}
