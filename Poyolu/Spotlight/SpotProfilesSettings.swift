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
    @State private var editing: SignInProfiles.Profile?
    var body: some View {
        SpotLabel("Active profile")
        SpotGroup {
            ProfileDropdown(style: .row)
        }
        note("Each profile has its own Spaces, tabs, sign-ins, cookies and storage. Switching returns to the last Space you used in that profile. History, bookmarks, downloads and Apple Passwords are shared. Private tabs are separate.")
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

/// An anchored system popover supports a context menu on each profile.
struct ProfileDropdown: View {
    enum Style { case capsule, compact, row, icon }
    @Environment(BrowserModel.self) private var model
    @State private var expanded = false
    let style: Style

    var body: some View {
        let name = model.profiles.label(for: model.profiles.preferredID)
        Button { expanded = true } label: {
            switch style {
            case .icon:
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .spotGlass(Circle())
            case .row:
                SpotRow(title: name) { Image(systemName: "chevron.up.chevron.down") }
            case .capsule:
                label(name).font(.subheadline.weight(.medium))
                    .padding(.horizontal, PoyoluSpacing.row)
                    .spotGlass(Capsule())
            case .compact:
                label(name).font(.caption.weight(.medium))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile")
        .accessibilityValue(name)
        .accessibilityHint("Switch, add or manage profiles")
        .popover(isPresented: $expanded) {
            ProfileChoices {
                expanded = false
                if style == .compact { model.isShowingPageMenu = false }
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private func label(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "person.crop.circle")
            Text(name).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2.bold())
        }.frame(minHeight: PoyoluSpacing.touch).contentShape(Rectangle())
    }
}

private struct ProfileChoices: View {
    @Environment(BrowserModel.self) private var model
    @State private var editing: SignInProfiles.Profile?
    @State private var adding = false
    @State private var draft = ""
    @State private var failed = false
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Profiles").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.top, 8)
                ForEach(model.profiles.all) { profile in
                    choice(profile)
                }
                Divider()
                Button {
                    draft = ""
                    adding = true
                } label: {
                    Label("Add Profile", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .padding(.horizontal, 12).contentShape(Rectangle())
                }
            }.padding(8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 288, height: min(420, 110 + 50 * CGFloat(model.profiles.all.count)))
        .sheet(item: $editing) { profile in
            ProfileDataSettings(profileID: profile.id, name: profile.name)
        }
        .alert("Add Profile", isPresented: $adding) {
            TextField("Name", text: $draft).autocorrectionDisabled()
            Button("Add") {
                guard model.profiles.canName(draft) else { return }
                if model.saveProfiles({ profiles in
                    if let id = profiles.add(draft) { profiles.prefer(id) }
                }) { close() } else { failed = true }
            }.disabled(!model.profiles.canName(draft))
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Use a unique name of 1–32 characters. Adding a profile switches to its own Spaces and website data.")
        }
        .alert("Couldn’t save this profile", isPresented: $failed) { Button("OK") {} }
    }

    private func choice(_ profile: SignInProfiles.Profile) -> some View {
        let current = profile.id == model.profiles.preferredID
        return HStack(spacing: 0) {
            Button {
                if current || model.saveProfiles({ $0.prefer(profile.id) }) { close() }
                else { failed = true }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: current ? "checkmark.circle.fill" : "person.crop.circle")
                        .foregroundStyle(current ? Color.accentColor : Color.secondary)
                    Text(profile.name).lineLimit(2)
                }.padding(.leading, 12)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(current ? .isSelected : [])
            .accessibilityAction(named: "Manage Profile") { editing = profile }
            .contextMenu {
                Button(profile.id == nil ? "Manage Auto-Clear" : "Rename & Auto-Clear",
                       systemImage: "person.crop.circle.badge.gearshape") { editing = profile }
            }
            Button { editing = profile } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Manage \(profile.name)")
        }
        .background(Color.accentColor.opacity(current ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 14))
    }
}
