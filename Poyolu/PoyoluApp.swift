import AVFoundation
import PoyoluCore
import PoyoluSync
import SwiftUI

@main
struct PoyoluApp: App {
    @State private var model: BrowserModel
    @State private var sync: SyncModel
    @State private var passwords: ZenPasswordsModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        PerformanceLog.shared.mark(.appInit)
        CrashReporter.shared.start()
        // Compile the drifting background's shaders while the rest starts up.
        DriftGPU.prewarm()
        // Page video and audio play like a media app: through the silent
        // switch, on in the background and in Picture in Picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let sync = SyncModel()
        _sync = State(initialValue: sync)
        _passwords = State(initialValue: ZenPasswordsModel(sync: sync))
        _model = State(initialValue: BrowserModel())
    }

    var body: some Scene {
        WindowGroup {
            BrowserView()
                .environment(model)
                .environment(sync)
                .environment(passwords)
                .overlay {
                    // Keep Private pages out of the app switcher snapshot.
                    if scenePhase != .active && model.selectedMode == .private {
                        Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
                    }
                }
                .onAppear {
                    // The window exists now: only now may web views be made
                    // (one made earlier crashes on the first touch).
                    model.windowDidAppear()
                    // Runs after the first frame has been handed to the screen.
                    DispatchQueue.main.async { PerformanceLog.shared.mark(.firstFrame) }
                }
                .onOpenURL { url in model.openExternally(url) }
                .task {
                    sync.onReceivedTabs = { [model] entries in
                        model.openReceivedTabs(entries.compactMap { URL(string: $0.url) })
                    }
                    sync.onSignOut = { [passwords, model] in
                        passwords.signedOut()
                        model.zen.signedOut()
                    }
                    sync.afterRefresh = { [model] session in
                        await model.zen.sync(session: session, browser: model)
                    }
                    model.zen.requestSync = { [sync] in
                        Task { await sync.refresh() }
                    }
                    await sync.receiveTabs()
                    await sync.refreshIfStale()
                }
                .onChange(of: scenePhase) { old, phase in
                    let previousPhase = old
                    switch phase {
                    case .background:
                        model.appDidEnterBackground()
                        passwords.lock()
                    case .inactive:
                        model.saveNow()
                        if previousPhase == .active { model.appWillResignActive() }
                    case .active:
                        model.appDidBecomeActive()
                        model.openPendingSharedURLs()
                        model.archiveStaleTabs()
                        Task {
                            await sync.receiveTabs()
                            await sync.refreshIfStale()
                        }
                    @unknown default: break
                    }
                }
        }
        .commands {
            BrowserCommands(model: model)
        }
    }
}

/// Hardware keyboard shortcuts (shown when holding ⌘ on iPad).
struct BrowserCommands: Commands {
    let model: BrowserModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { model.newTab(mode: .normal) }
                .keyboardShortcut("t")
            Button("New Private Tab") { model.newTab(mode: .private) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Close Tab") { model.closeSelectedTab() }
                .keyboardShortcut("w")
        }
        CommandMenu("Page") {
            Button("Open Location") { model.focusAddressBar() }
                .keyboardShortcut("l")
            Button("Reload") { model.reloadOrStop() }
                .keyboardShortcut("r")
            Button("Back") { model.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { model.goForward() }
                .keyboardShortcut("]")
            Divider()
            Button("Find in Page") { model.findInPage() }
                .keyboardShortcut("f")
            Button("Reader") { model.showReader() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Zoom In") { model.zoom(by: 1) }
                .keyboardShortcut("+")
            Button("Zoom Out") { model.zoom(by: -1) }
                .keyboardShortcut("-")
            Button("Actual Size") { model.zoom(by: 0) }
                .keyboardShortcut("0")
            Divider()
            Button("Pin to Essentials") { model.togglePinForSelectedPage() }
                .keyboardShortcut("d")
            Button("Copy Link") { model.copySelectedLink() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        CommandMenu("Tabs") {
            Button("Show All Tabs") { model.showTabOverview() }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
            Button("Next Tab") { model.cycleTabs(by: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { model.cycleTabs(by: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("History") { model.isShowingHistory = true }
                .keyboardShortcut("y")
            Button("Downloads") { model.isShowingDownloads = true }
                .keyboardShortcut("j", modifiers: [.command, .option])
        }
    }
}
