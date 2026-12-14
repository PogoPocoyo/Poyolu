import SwiftUI

/// Settings → Passwords & Passkeys.
struct PasswordsSettingsView: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        Form {
            Section {
                Text("Poyolu uses iOS AutoFill. Tap a username or password field, then pick a saved login above the keyboard. New passwords you create there are saved to Apple Passwords by iOS, not by Poyolu.")
                    .font(.callout)
            } header: {
                Text("Apple Passwords")
            }

            Section {
                LabeledContent("Passkeys in Poyolu", value: passkeyStateText)
                if PasskeySupport.state != .available, let url = model.selectedTab?.url {
                    Button("Open Current Page in Safari") { model.openInSafari(url) }
                }
            } header: {
                Text("Passkeys")
            } footer: {
                Text("iOS lets an app's web pages use passkeys only if Apple has approved that app as a browser. Sideloading can't add that approval, so if passkeys aren't available here, Poyolu offers Safari when a site asks for one. Poyolu never copies passwords or passkeys out of Apple Passwords.")
            }

        }
        .navigationTitle("Passwords & Passkeys")
    }

    private var passkeyStateText: String {
        switch PasskeySupport.state {
        case .available: return "Available"
        case .unavailable: return "Not available in this build"
        case .unknown: return "Unknown"
        }
    }
}
