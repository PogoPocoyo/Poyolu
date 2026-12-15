import PoyoluCore
import SwiftUI
import WebKit

@MainActor
enum SignInStores {
    /// Keep the original store intact, including all existing logins.
    static func store(for id: UUID?) -> WKWebsiteDataStore {
        guard let id else { return .default() }
        return WKWebsiteDataStore(forIdentifier: id)
    }
}

struct SpotProfilesSettings: View {
    @Environment(BrowserModel.self) private var model
    @State private var draft = ""
    @State private var editing: SignInProfiles.Profile?
    @State private var saveFailed = false

    var body: some View {
        SpotLabel("Use for new tabs")
        SpotGroup {
            ForEach(model.profiles.all) { profile in
                Button {
                    saveFailed = !model.saveProfiles { $0.prefer(profile.id) }
                } label: {
                    SpotRow(title: profile.name) {
                        if model.profiles.preferredID == profile.id {
                            Image(systemName: "checkmark").foregroundStyle(Spot.accent)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.profiles.preferredID == profile.id ? .isSelected : [])
            }
            HStack {
                TextField("New profile name", text: $draft).autocorrectionDisabled().onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.bordered)
                    .disabled(!model.profiles.canName(draft))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
        }
        note("Each profile keeps its own website sign-ins, cookies and storage. Open tabs stay in their original profile, including links you open from them. History, bookmarks, downloads and Apple Passwords are shared. Private tabs are separate.")
        if !draft.isEmpty && !model.profiles.canName(draft) {
            note("Choose a unique name of 1–32 characters.")
        }
        if saveFailed { note("Couldn’t save your changes. Try again.") }
        let id = model.profiles.preferredID
        SpotGroup {
            Button {
                withAnimation(Spot.motion) {
                    model.isShowingSettings = false
                    model.openInProfile(id)
                }
            } label: {
                SpotRow(title: "Open new tab in " + model.profiles.label(for: id)) {
                    Image(systemName: "plus.square.on.square")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 14)
        SpotLabel("Manage profiles and auto-clear")
        SpotGroup {
            ForEach(model.profiles.all) { profile in
                SpotLinkRow(title: profile.name, value: profile.autoClear.isEmpty ? "Off" : "\(profile.autoClear.count) sites") {
                    editing = profile
                }
            }
        }
        .sheet(item: $editing) { profile in
            ProfileDataSettings(profileID: profile.id, name: profile.name)
                .environment(model)
        }
        note("Choose a profile to select sites whose data should be removed automatically.")
    }

    private func add() {
        guard model.profiles.canName(draft) else { return }
        saveFailed = !model.saveProfiles { _ = $0.add(draft) }
        if !saveFailed { draft = "" }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Spot.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
    }
}

private struct ProfileDataSettings: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profileID: UUID?
    @State private var name: String
    @State private var sites: [String]?
    @State private var query = ""
    @State private var pending: String?
    @State private var saveFailed = false

    init(profileID: UUID?, name: String) {
        self.profileID = profileID
        _name = State(initialValue: name)
    }

    private var rules: Set<String> {
        model.profiles.all.first { $0.id == profileID }?.autoClear ?? []
    }

    var body: some View {
        NavigationStack {
            List {
                if let profileID {
                    Section("Profile name") {
                        HStack {
                            TextField("Name", text: $name)
                            Button("Rename") {
                                saveFailed = !model.saveProfiles { $0.rename(profileID, to: name) }
                            }
                            .disabled(!model.profiles.canName(name, excluding: model.profiles.all.firstIndex { $0.id == profileID })
                                      || name == model.profiles.label(for: profileID))
                        }
                    }
                }
                if saveFailed { Text("Couldn’t save your changes. Try again.").foregroundStyle(.red) }
                Section {
                    Text("After the last tab or preview for a selected site closes or navigates away, Poyolu removes that site's WebKit data in this profile. It checks again at launch. Open sites are skipped. History and downloaded files stay.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !rules.isEmpty {
                        ForEach(rules.sorted(), id: \.self) { site in
                            Toggle(site, isOn: Binding(get: { rules.contains(site) }, set: { on in
                                if !on { set(site, enabled: false) }
                            }))
                        }
                    }
                } header: { Text("Auto-clear") }
                Section("Choose from stored sites") {
                    if let sites {
                        TextField("Filter sites", text: $query)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        let matches = sites.filter {
                            !rules.contains($0) && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))
                        }
                        if matches.isEmpty {
                            Text(query.isEmpty ? "No more sites with saved data in this profile." : "No matching sites.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(matches, id: \.self) { site in
                            Button { pending = site } label: {
                                Label(site, systemImage: "plus.circle")
                            }
                        }
                    } else { ProgressView() }
                }
            }
            .navigationTitle(model.profiles.label(for: profileID))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Turn on auto-clear?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                   presenting: pending) { site in
                Button("Turn On", role: .destructive) { set(site, enabled: true) }
                Button("Cancel", role: .cancel) {}
            } message: { site in
                Text("This can sign you out and erase offline data for \(site), including subdomains grouped by WebKit, in \(model.profiles.label(for: profileID)). Other profiles are unaffected.")
            }
            .task(id: profileID) {
                let store = SignInStores.store(for: profileID)
                let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
                guard !Task.isCancelled else { return }
                sites = Set(records.map { SiteKey.normalizedHost($0.displayName) }.filter { !$0.isEmpty }).sorted()
            }
        }
    }

    private func set(_ site: String, enabled: Bool) {
        saveFailed = !model.saveProfiles { $0.setAutoClear(site, enabled: enabled, in: profileID) }
    }
}
