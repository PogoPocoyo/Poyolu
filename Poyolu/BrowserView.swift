import PoyoluCore
import PoyoluSync
import SwiftUI
import UIKit

/// The main screen: the Spotlight browser, with Settings and the Library
/// as full pages pushed in over it, and the app's alerts and sheets.
struct BrowserView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync
    @Environment(ZenPasswordsModel.self) private var passwords
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settingsMounted = false
    @State private var settingsRisen = false
    @State private var settingsTask: Task<Void, Never>?

    var body: some View {
        @Bindable var model = model
        @Bindable var sync = sync
        ZStack {
            Color.black.ignoresSafeArea()
            // One screen: start page, page, tab grid, search and menus.
            SpotBrowser()
                .environment(sync)
            if model.isShowingLibrary {
                LibraryView()
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(5)
            }
            // "Same sky": Settings has no background of its own. It stays
            // mounted while its groups sink away on closing.
            if settingsMounted {
                SettingsView()
                    .environment(sync)
                    .environment(passwords)
                    .environment(\.settingsRisen, settingsRisen)
                    .transition(.identity)
                    .zIndex(6)
            }
        }
        .onChange(of: model.isShowingSettings, initial: true) { _, showing in
            settingsTask?.cancel()
            if showing {
                settingsMounted = true
                // One frame on screen hidden, then rise.
                settingsTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(16))
                    guard !Task.isCancelled else { return }
                    settingsRisen = true
                }
            } else {
                settingsRisen = false
                settingsTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled, !model.isShowingSettings else { return }
                    settingsMounted = false
                }
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Spot.motion, value: model.isShowingLibrary)
        .sensoryFeedback(.selection, trigger: model.tabs.selectedID)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: model.isShowingTabSwitcher)
        // A tap of feedback when a tab opens or closes, and when a page is
        // pinned (success) or unpinned.
        .sensoryFeedback(.impact(weight: .light), trigger: model.tabs.tabs.count)
        .sensoryFeedback(trigger: model.essentials.pins.count) { old, new in
            new > old ? .success : .impact(weight: .light)
        }
        .tint(model.selectedMode == .private ? Theme.privateTint : Color.accentColor)
        .modifier(BrowserAlerts())
        .overlay {
            if model.isPrivateLocked && model.selectedMode == .private {
                PrivateLockView()
            }
        }
        .sheet(item: $model.peek, onDismiss: { model.peekDidDismiss() }) { peek in
            PeekView(webTab: peek)
                .environment(model)
        }
        .sheet(isPresented: $model.isEditingSiteStyle) {
            SiteStyleEditor()
                .environment(model)
        }
        .sheet(isPresented: $model.isShowingSyncedTabs) {
            DesktopMirrorView { url in model.openSyncedURL(url) }
        }
        .sheet(isPresented: $model.isShowingPairedInbox) {
            NavigationStack {
                PairedSendTabView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.isShowingPairedInbox = false }
                        }
                    }
            }
        }
        .fullScreenCover(item: $model.readerArticle) { article in
            ReaderView(article: article, isPrivate: model.selectedMode == .private)
                .environment(model)
        }
        .confirmationDialog(
            "Open in Another App?",
            isPresented: Binding(get: { model.pendingExternalURL != nil },
                                 set: { if !$0 { model.pendingExternalURL = nil } }),
            titleVisibility: .visible,
            presenting: model.pendingExternalURL
        ) { url in
            Button("Open") {
                UIApplication.shared.open(url)
                model.pendingExternalURL = nil
            }
            Button("Cancel", role: .cancel) { model.pendingExternalURL = nil }
        } message: { url in
            Text("This page wants to open a \(url.scheme ?? "") link outside Poyolu.")
        }
        .confirmationDialog(
            "Download in Private Tab?",
            isPresented: Binding(get: { model.pendingPrivateDownload != nil },
                                 set: { if !$0, let pending = model.pendingPrivateDownload {
                                     pending.decide(false)
                                     model.pendingPrivateDownload = nil
                                 } }),
            titleVisibility: .visible,
            presenting: model.pendingPrivateDownload
        ) { pending in
            Button("Download and Choose Where to Save") {
                pending.decide(true)
                model.pendingPrivateDownload = nil
            }
            Button("Cancel", role: .cancel) {
                pending.decide(false)
                model.pendingPrivateDownload = nil
            }
        } message: { pending in
            Text("\(pending.filename) will only be saved where you choose in Files. Poyolu won't list it in Downloads.")
        }
        .fileMover(isPresented: Binding(get: { model.downloads.pendingPrivateExport != nil },
                                        set: { if !$0 { model.downloads.finishPrivateExport() } }),
                   file: model.downloads.pendingPrivateExport?.fileURL) { _ in
            model.downloads.finishPrivateExport()
        }
    }

}

/// The app-wide alerts, kept apart from BrowserView's body so the compiler
/// can type-check it in reasonable time.
private struct BrowserAlerts: ViewModifier {
    @Environment(BrowserModel.self) private var model

    func body(content: Content) -> some View {
        content
            .alert("Passkey Sign-in Isn't Available Here",
                   isPresented: Binding(get: { model.passkeyFallbackURL != nil },
                                        set: { if !$0 { model.passkeyFallbackURL = nil } }),
                   presenting: model.passkeyFallbackURL) { url in
                Button("Open in Safari") {
                    model.openInSafari(url)
                    model.passkeyFallbackURL = nil
                }
                Button("Not Now", role: .cancel) { model.passkeyFallbackURL = nil }
            } message: { _ in
                Text("This build of Poyolu can't use passkeys, because iOS only allows that for browsers Apple has approved. If you didn't cancel the request yourself, open this page in Safari to sign in with your passkey.")
            }
            // HTTPS-only: the site has no working secure version.
            .alert("Not Secure",
                   isPresented: Binding(get: { model.insecurePrompt != nil },
                                        set: { if !$0 { model.insecurePrompt = nil } }),
                   presenting: model.insecurePrompt) { prompt in
                Button("Continue to Site", role: .destructive) { model.continueInsecure(prompt) }
                Button("Go Back", role: .cancel) { model.insecurePrompt = nil }
            } message: { prompt in
                Text("\(prompt.url.host ?? "This site") doesn't offer a secure connection. Others on the network could see or change what you send or see there.")
            }
            // Two-way Zen sync would delete several items in Zen: ask first.
            .alert("Remove in Zen Too?",
                   isPresented: Binding(get: { model.zen.pendingDeletion != nil },
                                        set: { _ in }),
                   presenting: model.zen.pendingDeletion) { _ in
                Button("Remove in Zen", role: .destructive) { model.zen.confirmDeletion() }
                Button("Keep in Zen", role: .cancel) { model.zen.keepInZen() }
            } message: { pending in
                Text(Self.zenDeletionMessage(pending))
            }
    }

    static func zenDeletionMessage(_ pending: ZenSyncStore.PendingDeletion) -> String {
        var parts: [String] = []
        if pending.bookmarks > 0 { parts.append(pending.bookmarks == 1 ? "1 bookmark" : "\(pending.bookmarks) bookmarks") }
        if pending.essentials > 0 { parts.append(pending.essentials == 1 ? "1 Essential" : "\(pending.essentials) Essentials") }
        return "\(parts.joined(separator: " and ")) removed here would also be removed in Zen. Keep in Zen puts them back here instead."
    }
}

/// A round glass button with an SF Symbol.
@MainActor
func glassIconButton(_ symbol: String, _ label: String, size: CGFloat = 48,
                     action: @escaping () -> Void) -> some View {
    let slack = max(0, (44 - size) / 2)
    return Button(action: action) {
        Image(systemName: symbol)
            .scaledFont(17, weight: .medium, relativeTo: .body)
            .glassCircle(size)
            // At least 44 points to tap, as Apple recommends, without
            // changing the button's drawn size or the layout.
            .padding(slack)
            .contentShape(Rectangle())
            .padding(-slack)
    }
    .buttonStyle(SinkButtonStyle())
    .accessibilityLabel(label)
}
