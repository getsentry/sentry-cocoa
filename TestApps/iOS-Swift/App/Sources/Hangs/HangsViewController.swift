import Darwin
import SentrySwift
import UIKit

final class HangsViewController: UIViewController {
    @IBOutlet private weak var flushStatusLabel: UILabel!

    private let hangStressor = MetricKitHangStressor()
    private let catalogService = MetricKitSample.CatalogService()
    private let checkoutService = MetricKitSample.CheckoutService()

    @IBAction func triggerCatalogHangDiagnostic(_ sender: UIButton) {
        hangStressor.start(workload: "catalog_refresh", operation: catalogService.refreshCatalog)
    }

    @IBAction func triggerCheckoutHangDiagnostic(_ sender: UIButton) {
        hangStressor.start(workload: "checkout", operation: checkoutService.checkout)
    }

    @IBAction func triggerFatalCatalogHangDiagnostic(_ sender: UIButton) {
        terminateWhileHung(workload: "catalog_refresh", operation: catalogService.refreshCatalog)
    }

    @IBAction func triggerFatalCheckoutHangDiagnostic(_ sender: UIButton) {
        terminateWhileHung(workload: "checkout", operation: checkoutService.checkout)
    }

    @IBAction func flushEvents(_ sender: UIButton) {
        sender.isEnabled = false
        flushStatusLabel.text = "Flushing…"
        DispatchQueue.global(qos: .utility).async { [weak self, weak sender] in
            SentrySDK.flush(timeout: 5)
            DispatchQueue.main.async { [weak self, weak sender] in
                self?.flushStatusLabel.text = "Flushed"
                sender?.isEnabled = true
            }
        }
    }

    private func terminateWhileHung(workload: String, operation: () throws -> Int) {
        // A self-SIGKILL leaves the episode unresolved without creating an independent crash report.
        let termination = DispatchWorkItem {
            kill(getpid(), SIGKILL)
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2, execute: termination)
        hangStressor.start(workload: workload, operation: operation)
        // If the workload returns early, don't allow the main run loop to recover before the kill.
        termination.wait()
    }
}
