import SwiftUI

struct AccountView: View {
    let openSyncedTabs: () -> Void

    var body: some View {
        Form {
            Section {
                Button("Open Desktop Tabs", action: openSyncedTabs)
            } footer: {
                Text("Use a read-only snapshot from desktop Zen. No Mozilla sign-in is needed.")
            }
            Section {
                NavigationLink("Send Tab over Tailscale") { PairedSendTabView() }
            }
            Section {
                Text("Mozilla Sync and Zen Passwords are unavailable in this build.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Desktop Sync")
    }
}
