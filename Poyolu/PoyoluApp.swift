import PoyoluCore
import SwiftUI

@main
struct PoyoluApp: App {
    @State private var model = BrowserModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            BrowserView()
                .environment(model)
                .overlay {
                    // Keep Private pages out of the app switcher snapshot.
                    if scenePhase != .active && model.selectedMode == .private {
                        Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
                    }
                }
                .onOpenURL { url in model.openExternally(url) }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: model.appDidEnterBackground()
                    case .inactive: model.saveNow()
                    case .active: model.openPendingSharedURLs()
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
            Button("Show All Tabs") { model.isShowingTabSwitcher = true }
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
