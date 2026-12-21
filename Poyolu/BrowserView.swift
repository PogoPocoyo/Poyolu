import PoyoluCore
import SwiftUI
import UIKit

/// The main screen: the Spotlight browser, with Settings and the Library
/// as full pages pushed in over it, and the app's alerts and sheets.
struct BrowserView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsAppearance.motionKey) private var settingsAnimations = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(SettingsAppearance.flatKey) private var settingsFlat = false
    @Environment(\.poyoluLowPower) private var saving
    @State private var settingsMounted = false
    @State private var settingsRisen = false
    @State private var settingsDismissal: UUID?
    @State private var settingsTask: Task<Void, Never>?

    var body: some View {
        @Bindable var model = model
        ZStack {
            Color.black.ignoresSafeArea()
            // One screen: start page, page, tab grid, search and menus.
            SpotBrowser()
                .allowsHitTesting(!settingsMounted)
                .accessibilityHidden(settingsMounted)
            if model.isShowingLibrary {
                LibraryView()
                    .allowsHitTesting(!settingsMounted)
                    .accessibilityHidden(settingsMounted)
                    .transition(reduceMotion || saving ? .opacity : .move(edge: .trailing))
                    .zIndex(5)
            }
            // Keep the actual browser mounted underneath the Settings material.
            if settingsMounted {
                SettingsView()
                    .environment(\.settingsRisen, settingsRisen)
                    .background {
                        ZStack {
                            if settingsFlat || reduceTransparency {
                                Color(white: 0.18)
                            } else {
                                Rectangle().fill(.regularMaterial)
                                Color.black.opacity(0.43)
                            }
                        }
                        .environment(\.colorScheme, .dark)
                        .ignoresSafeArea()
                        .opacity(settingsRisen ? 1 : 0)
                        .animation(settingsAnimations && !reduceMotion && !saving ? PoyoluMotion.rearrange : nil,
                                   value: settingsRisen)
                    }
                    // Fade the entire Settings layer together, including its
                    // material, headings, and search results.
                    .opacity(settingsDismissal == nil ? 1 : 0)
                    .allowsHitTesting(settingsDismissal == nil)
                    .accessibilityHidden(settingsDismissal != nil)
                    .accessibilityElement(children: .contain)
                    .transition(.identity)
                    .zIndex(6)
            }
        }
        .onChange(of: model.isShowingSettings, initial: true) { _, showing in
            settingsTask?.cancel()
            guard settingsAnimations && !reduceMotion && !saving else {
                settingsMounted = showing
                settingsRisen = showing
                settingsDismissal = nil
                return
            }
            if showing {
                settingsDismissal = nil
                settingsMounted = true
                // One frame on screen hidden, then rise.
                settingsTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(16))
                    guard !Task.isCancelled, model.isShowingSettings else { return }
                    settingsRisen = true
                }
            } else if settingsMounted {
                // Do not run the entry cascade in reverse: its delayed
                // labels would remain after the glass had disappeared.
                let dismissal = UUID()
                withAnimation(PoyoluMotion.rearrange, completionCriteria: .removed) {
                    settingsDismissal = dismissal
                } completion: {
                    guard settingsDismissal == dismissal, !model.isShowingSettings else { return }
                    settingsMounted = false
                    settingsRisen = false
                    settingsDismissal = nil
                }
            }
        }
        .animation(reduceMotion || saving ? PoyoluMotion.fade : Spot.motion, value: model.isShowingLibrary)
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
        .sheet(item: $model.browserTool) { tool in
            BrowserToolSheet(tool: tool).environment(model)
        }
        .sheet(item: $model.peek, onDismiss: { model.peekDidDismiss() }) { peek in
            PeekView(webTab: peek)
                .environment(model)
        }
        .sheet(isPresented: $model.isEditingSiteStyle) {
            SiteStyleEditor()
                .environment(model)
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
                model.pendingExternalURL = nil
                if model.selectedMode != .private { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) { model.pendingExternalURL = nil }
        } message: { url in
            Text("This page wants to open a \(url.scheme ?? "") link outside Poyolu.")
        }
        .confirmationDialog(
            "Download in Private Tab?",
            isPresented: Binding(get: { model.pendingPrivateDownload != nil },
                                 set: { if !$0, let pending = model.pendingPrivateDownload {
                                     model.resolvePrivateDownload(pending.id, allowed: false)
                                 } }),
            titleVisibility: .visible,
            presenting: model.pendingPrivateDownload
        ) { pending in
            Button("Download and Choose Where to Save") {
                model.resolvePrivateDownload(pending.id, allowed: true)
            }
            Button("Cancel", role: .cancel) {
                model.resolvePrivateDownload(pending.id, allowed: false)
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
