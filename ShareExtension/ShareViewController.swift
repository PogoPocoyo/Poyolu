import UIKit
import UniformTypeIdentifiers

/// "Poyolu" in the share sheet: queues the shared link for Poyolu, which
/// opens it in a new tab the next time it comes to the foreground.
final class ShareViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = "Sending to Poyolu…"
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
        ])
        Task { await handleShare() }
    }

    private func handleShare() async {
        let url = await sharedURL()
        let message: String
        if let url, SharedQueue.add(url) {
            message = "Sent to Poyolu.\nOpen Poyolu to see it in a new tab."
        } else if url == nil {
            message = "There's no web link to send."
        } else {
            message = "Poyolu couldn't receive the link. Its app group isn't available in this build."
        }
        label.text = message
        try? await Task.sleep(for: .seconds(1.3))
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func sharedURL() async -> URL? {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL,
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                return url
            }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
               let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                return url
            }
        }
        return nil
    }
}

/// Same storage as the app's SharedInbox.
enum SharedQueue {
    static func add(_ url: URL) -> Bool {
        guard let defaults = UserDefaults(suiteName: "group.com.pogopocoyo.Poyolu") else { return false }
        var pending = defaults.stringArray(forKey: "pendingSharedURLs") ?? []
        pending.append(url.absoluteString)
        defaults.set(Array(pending.suffix(50)), forKey: "pendingSharedURLs")
        return true
    }
}
