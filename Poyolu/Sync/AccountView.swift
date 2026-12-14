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
                Text("Mozilla Sync, Send Tab, and Zen Passwords are unavailable in this build.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Desktop Sync")
    }
}
