import PoyoluSync
import UIKit
import UniformTypeIdentifiers

/// "Poyolu" in the share sheet: open the shared link in Poyolu, or send it
/// to another device on the Mozilla account (such as Zen on a computer).
final class ShareViewController: UIViewController {
    private let stack = UIStackView()
    private let label = UILabel()
    private var url: URL?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -8),
        ])
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.text = "Loading…"
        stack.addArrangedSubview(label)
        Task { await load() }
    }

    private func load() async {
        url = await sharedURL()
        guard let url else { return finish("There's no web link to send.") }
        label.text = url.host ?? url.absoluteString

        addButton("Open in Poyolu", style: .borderedProminent) { [weak self] in
            self?.finish(SharedQueue.add(url) ? "Sent to Poyolu.\nOpen Poyolu to see it in a new tab."
                                               : "Poyolu couldn't receive the link. Its app group isn't available in this build.")
        }
        if let account = Keychain.shared().value(FxAAccountState.self, for: "fxa.account") {
            for target in SharedQueue.sendTargets() {
                addButton("Send to \(target.name)", style: .bordered) { [weak self] in
                    self?.send(url, to: target, account: account)
                }
            }
        }
        addButton("Cancel", style: .borderless) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func addButton(_ title: String, style: ButtonStyle, action: @escaping () -> Void) {
        var configuration: UIButton.Configuration
        switch style {
        case .borderedProminent: configuration = .borderedProminent()
        case .bordered: configuration = .bordered()
        case .borderless: configuration = .borderless()
        }
        configuration.title = title
        configuration.buttonSize = .large
        stack.addArrangedSubview(UIButton(configuration: configuration, primaryAction: UIAction { _ in action() }))
    }

    private enum ButtonStyle { case borderedProminent, bordered, borderless }

    private func send(_ url: URL, to target: SharedQueue.Target, account: FxAAccountState) {
        for case let button as UIButton in stack.arrangedSubviews { button.isEnabled = false }
        label.text = "Sending to \(target.name)…"
        Task {
            let device = FxAClient.Device(id: target.id, name: target.name, type: "desktop", isCurrentDevice: false,
                                          lastAccess: nil, sendTabKeys: target.keys)
            do {
                try await FxAClient(transport: URLSessionTransport()).sendTab(title: "", url: url, to: device, account: account)
                finish("Sent to \(target.name).")
            } catch {
                finish("Couldn't send to \(target.name). Try again from Poyolu.")
            }
        }
    }

    private func finish(_ message: String) {
        for view in stack.arrangedSubviews where view !== label { view.removeFromSuperview() }
        label.text = message
        Task {
            try? await Task.sleep(for: .seconds(1.3))
            extensionContext?.completeRequest(returningItems: nil)
        }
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

/// Same storage as the app's SharedInbox and SharedSendTargets.
enum SharedQueue {
    static let appGroup = "group.com.pogopocoyo.Poyolu"

    struct Target: Codable {
        var id: String
        var name: String
        var keys: String
    }

    static func add(_ url: URL) -> Bool {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return false }
        var pending = defaults.stringArray(forKey: "pendingSharedURLs") ?? []
        pending.append(url.absoluteString)
        defaults.set(Array(pending.suffix(50)), forKey: "pendingSharedURLs")
        return true
    }

    static func sendTargets() -> [Target] {
        guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: "sendTabDevices") else { return [] }
        return (try? JSONDecoder().decode([Target].self, from: data)) ?? []
    }
}
