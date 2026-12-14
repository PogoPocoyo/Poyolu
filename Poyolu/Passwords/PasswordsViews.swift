import PoyoluSync
import SwiftUI

/// Settings → Passwords & Passkeys.
struct PasswordsSettingsView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync
    @Environment(ZenPasswordsModel.self) private var passwords
    @State private var confirmTurnOff = false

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

            Section {
                if !sync.isSignedIn {
                    Text("Zen password sync is unavailable without an approved Mozilla sign-in. Apple Passwords is unchanged.")
                        .foregroundStyle(.secondary)
                } else if passwords.isEnabled {
                    NavigationLink("Zen Passwords") {
                        ZenPasswordsView().environment(passwords)
                    }
                    Button("Turn Off Zen Passwords", role: .destructive) { confirmTurnOff = true }
                } else {
                    Button("Turn On Zen Passwords") { Task { await passwords.enable() } }
                }
            } header: {
                Text("Zen Passwords")
            } footer: {
                Text("Shows the logins Zen saves to your Mozilla account, using Mozilla's own logins sync component. Passwords appear only after Face ID or your passcode. Editing stays off until you prove with a test login that edits sync both ways.")
            }
        }
        .navigationTitle("Passwords & Passkeys")
        .confirmationDialog("Turn off Zen Passwords?", isPresented: $confirmTurnOff, titleVisibility: .visible) {
            Button("Turn Off", role: .destructive) { Task { await passwords.disable() } }
        } message: {
            Text("Poyolu deletes its copy of your Zen passwords from this device. Nothing changes in Zen.")
        }
    }

    private var passkeyStateText: String {
        switch PasskeySupport.state {
        case .available: return "Available"
        case .unavailable: return "Not available in this build"
        case .unknown: return "Unknown"
        }
    }
}

struct ZenPasswordsView: View {
    @Environment(ZenPasswordsModel.self) private var passwords
    @State private var search = ""
    @State private var isAdding = false

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(passwords.phase == .syncing ? "Syncing…" : passwords.lastSynced == nil ? "Not synced yet" : "Up to Date")
                        if let last = passwords.lastSynced {
                            Text("Last updated \(last.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !passwords.pending.isEmpty {
                            Text("\(passwords.pending.count) edit\(passwords.pending.count == 1 ? "" : "s") waiting to sync")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if let error = passwords.lastError {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                    }
                    Spacer()
                    if passwords.phase == .syncing {
                        ProgressView()
                    } else {
                        Button("Sync Now") { Task { await passwords.syncNow() } }.buttonStyle(.borderless)
                    }
                }
            }

            if !passwords.conflicts.isEmpty {
                Section("Changed on Another Device") {
                    ForEach(passwords.conflicts) { conflict in
                        NavigationLink {
                            ConflictView(conflict: conflict).environment(passwords)
                        } label: {
                            Label(conflict.current?.displayHost ?? conflict.edit.base?.origin ?? "Login",
                                  systemImage: "exclamationmark.triangle")
                        }
                    }
                }
            }

            if !passwords.writesAllowed {
                Section {
                    NavigationLink("Set Up Editing") {
                        PasswordCheckView().environment(passwords)
                    }
                } footer: {
                    Text("Zen Passwords is read-only until a test login proves that an edit in Poyolu reaches Zen and an edit in Zen reaches Poyolu.")
                }
            }

            Section {
                if passwords.isUnlocked {
                    ForEach(filtered) { login in
                        NavigationLink {
                            LoginDetailView(loginID: login.id).environment(passwords)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(login.displayHost)
                                Text(login.fields.username.isEmpty ? "No username" : login.fields.username)
                                    .font(.caption).foregroundStyle(.secondary)
                                if passwords.pendingEdit(for: login.id) != nil {
                                    Text("Waiting to sync").font(.caption2).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                    if passwords.logins.isEmpty {
                        Text("No saved logins yet.").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Unlock to Show \(passwords.logins.count) Logins") { Task { _ = await passwords.unlock() } }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Zen Passwords")
        .toolbar {
            if passwords.writesAllowed && passwords.isUnlocked {
                Button { isAdding = true } label: { Label("Add Login", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $isAdding) {
            LoginEditView(login: nil).environment(passwords)
        }
        .task { await passwords.syncNow() }
    }

    private var filtered: [SavedLogin] {
        guard !search.isEmpty else { return passwords.logins }
        return passwords.logins.filter {
            $0.fields.origin.localizedCaseInsensitiveContains(search) || $0.fields.username.localizedCaseInsensitiveContains(search)
        }
    }
}

struct LoginDetailView: View {
    @Environment(ZenPasswordsModel.self) private var passwords
    @Environment(\.dismiss) private var dismiss
    let loginID: String
    @State private var showPassword = false
    @State private var isEditing = false
    @State private var confirmDelete = false
    @State private var copied = false

    private var login: SavedLogin? { passwords.logins.first { $0.id == loginID } }

    var body: some View {
        Form {
            if let login, passwords.isUnlocked {
                Section {
                    LabeledContent("Website", value: login.fields.origin)
                    LabeledContent("Username", value: login.fields.username.isEmpty ? "None" : login.fields.username)
                    HStack {
                        Text("Password")
                        Spacer()
                        Text(showPassword ? login.fields.password : String(repeating: "•", count: 10))
                            .font(.body.monospaced())
                            .textSelection(.disabled)
                    }
                    Button(showPassword ? "Hide Password" : "Show Password") { showPassword.toggle() }
                    Button(copied ? "Copied for 1 Minute" : "Copy Password") {
                        passwords.copyPassword(login)
                        copied = true
                    }
                } footer: {
                    if let changed = login.timePasswordChanged {
                        Text("Password last changed \(changed.formatted(date: .abbreviated, time: .omitted)).")
                    }
                }
                if passwords.pendingEdit(for: login.id) != nil {
                    Section {
                        Label("Your edit is waiting to sync.", systemImage: "clock.arrow.circlepath")
                    }
                }
                if passwords.writesAllowed {
                    Section {
                        Button("Edit") { isEditing = true }
                        Button("Delete Login", role: .destructive) { confirmDelete = true }
                    }
                }
            } else if login == nil {
                Text("This login is no longer saved.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(login?.displayHost ?? "Login")
        .sheet(isPresented: $isEditing) {
            if let login { LoginEditView(login: login).environment(passwords) }
        }
        .confirmationDialog("Delete this saved login?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let login else { return }
                Task {
                    await passwords.save(.delete(login))
                    dismiss()
                }
            }
        } message: {
            Text("It's removed from Zen and your other devices too. Your account on the website isn't affected.")
        }
        .onDisappear { showPassword = false }
    }
}

struct LoginEditView: View {
    @Environment(ZenPasswordsModel.self) private var passwords
    @Environment(\.dismiss) private var dismiss
    let login: SavedLogin?
    @State private var origin = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if login == nil {
                        TextField("Website (https://…)", text: $origin)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        LabeledContent("Website", value: origin)
                    }
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textContentType(.none)
                    SecureField("Password", text: $password)
                        .textContentType(.none)
                } footer: {
                    Text("This only changes what Zen and Poyolu have saved. It doesn't change your password on the website. To change that, use the website's own settings first, then update it here.")
                }
            }
            .navigationTitle(login == nil ? "Add Login" : "Edit Login")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!isValid)
                }
            }
            .onAppear {
                if let login {
                    origin = login.fields.origin
                    username = login.fields.username
                    password = login.fields.password
                }
            }
        }
    }

    private var normalizedOrigin: String? {
        guard let url = URL(string: origin.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = url.host else { return nil }
        return "\(scheme)://\(host)\(url.port.map { ":\($0)" } ?? "")"
    }

    private var isValid: Bool { !password.isEmpty && (login != nil || normalizedOrigin != nil) }

    private func save() {
        if let login {
            var fields = login.fields
            fields.username = username
            fields.password = password
            Task { await passwords.save(.update(login, to: fields)) }
        } else if let normalizedOrigin {
            let fields = LoginFields(origin: normalizedOrigin, username: username, password: password, formActionOrigin: normalizedOrigin)
            Task { await passwords.save(.add(fields)) }
        }
        dismiss()
    }
}

struct ConflictView: View {
    @Environment(ZenPasswordsModel.self) private var passwords
    @Environment(\.dismiss) private var dismiss
    let conflict: LoginConflict
    @State private var showPasswords = false

    var body: some View {
        Form {
            Section {
                Text("This login changed on another device after you started editing it in Poyolu. Nothing was overwritten. Choose which version to keep.")
                    .font(.callout)
            }
            Section("Your Edit in Poyolu") {
                fields(conflict.edit.edited, deleted: conflict.edit.kind == .delete)
            }
            Section("Now Saved (from Another Device)") {
                fields(conflict.current?.fields, deleted: conflict.current == nil)
            }
            Section {
                if passwords.isUnlocked {
                    Toggle("Show Passwords", isOn: $showPasswords)
                }
                Button("Keep My Edit") { resolve(.keepMine) }
                Button("Keep the Other Device's Version") { resolve(.keepTheirs) }
            }
        }
        .navigationTitle("Choose a Version")
    }

    @ViewBuilder
    private func fields(_ fields: LoginFields?, deleted: Bool) -> some View {
        if deleted || fields == nil {
            Text("Deleted").foregroundStyle(.secondary)
        } else if let fields {
            LabeledContent("Username", value: fields.username.isEmpty ? "None" : fields.username)
            LabeledContent("Password", value: showPasswords ? fields.password : String(repeating: "•", count: 10))
        }
    }

    private func resolve(_ resolution: LoginConflict.Resolution) {
        Task {
            await passwords.resolve(conflict, resolution)
            dismiss()
        }
    }
}

/// Proves, with a throwaway login, that edits sync both ways between Poyolu and Zen.
struct PasswordCheckView: View {
    @Environment(ZenPasswordsModel.self) private var passwords

    var body: some View {
        let check = passwords.check
        Form {
            switch check.step {
            case .notStarted:
                Section {
                    Text("Poyolu will add a test login for \(CheckSite.name) with a made-up username and password, and sync it to Zen. Then you'll change it in Zen, and Poyolu will change it back. Your real logins aren't touched.")
                    Button("Add Test Login") { Task { await passwords.startCheck() } }
                        .disabled(passwords.phase == .syncing)
                }
            case .waitingForZenEdit:
                Section("Step 1 of 2: Edit in Zen") {
                    Text("On your computer, open Zen's passwords (Settings → Passwords), sync, and find \(CheckSite.name) with username \(check.username).")
                    Text("Change its password to:")
                    Text(check.zenCode).font(.title3.monospaced()).textSelection(.enabled)
                    Text("Save it in Zen, let Zen sync, then tap Check.")
                    Button("Check for Zen's Edit") { Task { await passwords.syncNow() } }
                        .disabled(passwords.phase == .syncing)
                }
            case .waitingForZenToShowPoyoluEdit:
                Section("Step 2 of 2: Check Zen") {
                    Label("Zen's edit reached Poyolu.", systemImage: "checkmark.circle")
                    Text("Poyolu changed the test password to:")
                    Text(check.poyoluCode).font(.title3.monospaced()).textSelection(.enabled)
                    Text("Sync Zen, open the test login again and check it shows this password.")
                    Button("Zen Shows This Password") { Task { await passwords.confirmZenShowsPoyoluEdit() } }
                    Button("Sync Again") { Task { await passwords.syncNow() } }
                        .disabled(passwords.phase == .syncing)
                }
            case .passed:
                Section {
                    Label("Edits sync both ways. Editing is on, and the test login was deleted.", systemImage: "checkmark.seal")
                }
            }
            if let error = passwords.lastError {
                Section { Text(error).foregroundStyle(.red) }
            }
            if check.step != .notStarted && check.step != .passed {
                Section {
                    Button("Start Over", role: .destructive) { Task { await passwords.restartCheck() } }
                }
            }
        }
        .navigationTitle("Set Up Editing")
    }

    private enum CheckSite {
        static let name = URL(string: PasswordSyncCheck.origin)?.host ?? "poyolu-sync-check.invalid"
    }
}
