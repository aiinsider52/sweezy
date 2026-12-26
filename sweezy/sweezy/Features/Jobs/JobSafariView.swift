import SafariServices
import SwiftUI

/// The page of an employer inside the app. Nothing is filled in and nothing is read there.
/// Its close button dismisses the page itself. Dismissing it a second time would close the screen below.
struct JobSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.barCollapsingEnabled = false
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
