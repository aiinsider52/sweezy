import MessageUI
import SwiftUI

/// The mail with everything in it. The person reads it and taps Send, nothing goes out by itself.
struct JobMailComposer: UIViewControllerRepresentable {
    let address: String
    let subject: String
    let text: String
    let files: [URL]
    let onClose: (JobMailAnswer) -> Void

    static var canSend: Bool { MFMailComposeViewController.canSendMail() }

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients([address])
        controller.setSubject(subject)
        controller.setMessageBody(text, isHTML: false)
        for file in files {
            if let data = try? Data(contentsOf: file) { controller.addAttachmentData(data, mimeType: "application/pdf", fileName: file.lastPathComponent) }
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let onClose: (JobMailAnswer) -> Void
        init(onClose: @escaping (JobMailAnswer) -> Void) { self.onClose = onClose }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            onClose(JobMailAnswer(result))
        }
    }
}

/// For phones without an account in Mail: the files go to the app the person writes mails with.
struct JobShareSheet: UIViewControllerRepresentable {
    /// The words of the mail. Mail apps put them above the files.
    let text: String
    let files: [URL]
    /// Only after something was picked, not after a cancel.
    let onShared: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text] + files, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, isDone, _, _ in if isDone { onShared() } }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
