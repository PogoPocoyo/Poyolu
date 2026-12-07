import PoyoluSync
import SwiftUI

/// Settings → Mozilla Account.
struct AccountView: View {
    @Environment(SyncModel.self) private var sync
    @State private var confirmSignOut = false
    let openSyncedTabs: () -> Void

    var body: some View {
        Form {
            if sync.isSignedIn {
                Section {
                    LabeledContent("Signed In As", value: sync.email ?? sync.displayName ?? "Mozilla account")
                    SyncStatusRow()
                    Button("Show Synced Tabs", action: openSyncedTabs)
                }
                Section {
                    if sync.sendTargets.isEmpty {
                        Text("No other devices can receive tabs yet.").foregroundStyle(.secondary)
                    }
                    ForEach(sync.sendTargets) { device in
                        Label(device.name, systemImage: device.type == "mobile" ? "iphone" : "desktopcomputer")
                    }
                } header: {
                    Text("Send Tab Devices")
                } footer: {
                    Text("Send normal tabs to these devices from the ⋯ menu or the share sheet. Private tabs are never sent or synced. Tabs sent to \(SyncModel.deviceName) open when you come back to Poyolu.")
                }
                Section {
                    Button("Sign Out", role: .destructive) { confirmSignOut = true }
                }
            } else {
                Section {
                    Button("Sign In with Mozilla Account") { sync.beginSignIn() }
                } footer: {
                    Text("See your Zen spaces, Essentials and the tabs open on your computer, and send tabs both ways. Poyolu only reads your synced tabs and spaces; it never closes, moves or changes them.")
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text("Mozilla only gives sync access to approved apps, so Poyolu signs in using Firefox's public app ID. Mozilla sees Poyolu as Firefox and could stop allowing this at any time.")
            }
        }
        .navigationTitle("Mozilla Account")
        .confirmationDialog("Sign out of your Mozilla account?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await sync.signOut() } }
        } message: {
            Text("Poyolu removes this device from your account. Nothing on your other devices changes.")
        }
    }
}
