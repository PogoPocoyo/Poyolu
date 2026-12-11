import PoyoluSync
import SwiftUI

/// Devices, their open tabs and Zen spaces, read from Sync. Tapping a tab
/// opens it in a new local tab; nothing here changes the other device.
struct SyncedTabsView: View {
    @Environment(SyncModel.self) private var sync
    @Environment(\.dismiss) private var dismiss
    let open: (URL) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SyncStatusRow()
                }
                if let snapshot = sync.snapshot {
                    if !snapshot.spaces.essentials.isEmpty {
                        Section {
                            ForEach(snapshot.spaces.essentials) { tab in
                                SyncedTabRow(title: tab.title, url: tab.url, detail: nil, open: openAndDismiss)
                            }
                        } header: {
                            Text("Zen Essentials")
                        } footer: {
                            Text("Synced from Zen. They're separate from your Poyolu Essentials and don't change them.")
                        }
                    }
                    Section {
                        if snapshot.devices.isEmpty {
                            Text("No other devices have synced open tabs yet.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(snapshot.devices) { device in
                            NavigationLink {
                                DeviceTabsView(device: device, groups: snapshot.groups(for: device),
                                               hasSpaces: snapshot.hasSpaces, open: openAndDismiss)
                            } label: {
                                DeviceRow(device: device)
                            }
                        }
                    } header: {
                        Text("Devices")
                    }
                    if !snapshot.hasSpaces {
                        Section {
                            Text("No Zen spaces were found on this account. In Zen, turn on syncing for Spaces to see them here.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if sync.status.state != .syncing {
                    Text("Nothing synced yet.")
                        .foregroundStyle(.secondary)
                }
            }
            .refreshable { await sync.refresh() }
            .navigationTitle("Synced Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDoneButton { dismiss() }
                }
            }
            .task { await sync.refresh() }
        }
    }

    private func openAndDismiss(_ url: URL) {
        open(url)
        dismiss()
    }
}

struct SyncStatusRow: View {
    @Environment(SyncModel.self) private var sync

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                switch sync.status.state {
                case .syncing:
                    Text("Syncing…")
                case .failed:
                    Text("Sync Failed").foregroundStyle(.red)
                    if let error = sync.status.lastError {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                case .idle:
                    Text(sync.status.lastSynced == nil ? "Not synced yet" : "Up to Date")
                }
                if let last = sync.status.lastSynced {
                    Text("Last updated \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if sync.status.state == .syncing {
                ProgressView()
            } else {
                Button("Sync Now") { Task { await sync.refresh() } }
                    .buttonStyle(.borderless)
            }
        }
    }
}

private struct DeviceRow: View {
    let device: SyncedDevice

    var body: some View {
        HStack {
            Image(systemName: device.type == "mobile" ? "iphone" : device.type == "tablet" ? "ipad" : "desktopcomputer")
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                Text("\(device.tabs.count) tabs · updated \(device.modified.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct DeviceTabsView: View {
    let device: SyncedDevice
    let groups: DeviceTabGroups
    let hasSpaces: Bool
    let open: (URL) -> Void

    var body: some View {
        List {
            if hasSpaces {
                Section("Spaces") {
                    ForEach(groups.spaces) { group in
                        NavigationLink {
                            SpaceTabsView(group: group, deviceName: device.name, open: open)
                        } label: {
                            HStack {
                                SpaceIcon(icon: group.space.icon)
                                Text(group.space.name)
                                Spacer()
                                if !group.openTabs.isEmpty {
                                    Text("\(group.openTabs.count) open")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            if !groups.otherTabs.isEmpty {
                Section {
                    ForEach(Array(groups.otherTabs.enumerated()), id: \.offset) { _, tab in
                        SyncedTabRow(title: tab.title, url: tab.url, detail: nil, open: open)
                    }
                } header: {
                    Text(hasSpaces ? "Other Tabs" : "Open Tabs")
                } footer: {
                    if hasSpaces {
                        Text("Zen didn't say which space these tabs belong to, so they're listed here instead of guessing.")
                    }
                }
            }
            if device.tabs.isEmpty {
                Text("No open tabs.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(device.name)
    }
}

struct SpaceTabsView: View {
    let group: DeviceTabGroups.SpaceTabs
    let deviceName: String
    let open: (URL) -> Void

    var body: some View {
        List {
            Section("Open on \(deviceName)") {
                if group.openTabs.isEmpty {
                    Text("None that Zen placed in this space.").foregroundStyle(.secondary)
                }
                ForEach(Array(group.openTabs.enumerated()), id: \.offset) { _, tab in
                    SyncedTabRow(title: tab.title, url: tab.url, detail: nil, open: open)
                }
            }
            if !group.space.tabs.isEmpty {
                Section("Synced in This Space") {
                    ForEach(group.space.tabs) { tab in
                        SyncedTabRow(title: tab.title, url: tab.url, detail: tab.folderName, open: open)
                    }
                }
            }
        }
        .navigationTitle(group.space.name)
    }
}

private struct SpaceIcon: View {
    let icon: String?

    var body: some View {
        // Zen stores either an emoji or an internal icon path; only emoji can be shown here.
        if let icon, icon.count <= 2, icon.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
            Text(icon).frame(width: 28)
        } else {
            Image(systemName: "square.stack").frame(width: 28)
        }
    }
}

struct SyncedTabRow: View {
    let title: String
    let url: String
    let detail: String?
    let open: (URL) -> Void

    var body: some View {
        Button {
            if let url = URL(string: url) { open(url) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1).foregroundStyle(.primary)
                Text([detail, URL(string: url)?.host].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
