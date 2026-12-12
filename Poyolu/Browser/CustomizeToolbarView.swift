import SwiftUI

/// Customize the navigation bar, as in Quiche: presets, one or two rows,
/// glass, what the address shows, where it sits, gestures, per-site
/// settings, and where each control goes (bar, menu or off), with a live
/// preview.
struct CustomizeToolbarView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    preview
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section("Presets") {
                    HStack(spacing: 10) {
                        ForEach(ToolbarConfig.Preset.allCases) { preset in
                            let selected = model.toolbar.matchingPreset == preset
                            Button {
                                withAnimation(.poyoluMorph) { model.toolbar.apply(preset) }
                            } label: {
                                Text(preset.title)
                                    .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .foregroundStyle(selected ? Theme.sandInk : Color.primary)
                                    .background(Capsule().fill(selected ? Theme.sand : Color.primary.opacity(0.07)))
                            }
                            .buttonStyle(SinkButtonStyle())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section("Toolbar") {
                    Picker("Layout", selection: $model.toolbar.layout.animation(.poyoluMorph)) {
                        ForEach(IslandLayout.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Glass", selection: $model.toolbar.glass.animation(.poyoluMorph)) {
                        ForEach(IslandGlass.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Address bar shows", selection: $model.toolbar.address.animation(.poyoluMorph)) {
                        ForEach(AddressDisplay.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Position", selection: $model.toolbar.barPosition.animation(.poyoluMorph)) {
                        ForEach(BarPosition.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Shrink While Scrolling", isOn: Binding(
                        get: { model.settings.hideToolbarOnScroll },
                        set: { value in model.updateSettings { $0.hideToolbarOnScroll = value } }))
                }

                Section {
                    Picker("Swipe Sideways", selection: $model.toolbar.sideSwipeAction) {
                        ForEach(SideSwipeAction.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Swipe Up", selection: $model.toolbar.upSwipeAction) {
                        ForEach(UpSwipeAction.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Press and Hold Address", selection: $model.toolbar.holdAction) {
                        ForEach(HoldAction.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Gestures")
                } footer: {
                    Text("Gestures on the bar. Press and hold Back for your history on that tab.")
                }

                if !model.siteBars.isEmpty {
                    Section {
                        ForEach(model.siteBars.keys.sorted(), id: \.self) { site in
                            let bar = model.siteBars[site] ?? SiteBar()
                            LabeledContent(site) {
                                Text(siteSummary(bar))
                            }
                        }
                        .onDelete { offsets in
                            let keys = model.siteBars.keys.sorted()
                            for index in offsets { model.siteBars[keys[index]] = nil }
                        }
                    } header: {
                        Text("Per-Site Settings")
                    } footer: {
                        Text("Set from a page's menu. Swipe left to go back to your usual settings for a site.")
                    }
                }

                Section {
                    ForEach(model.toolbar.entries) { entry in
                        row(entry)
                    }
                    .onMove { offsets, destination in
                        withAnimation(.poyoluMorph) {
                            model.toolbar.move(fromOffsets: offsets, toOffset: destination)
                        }
                    }
                } header: {
                    Text("Controls")
                } footer: {
                    Text("Drag to change the order on the island. The address and the menu always stay on the island, so you can always reach everything else.")
                }

                Section {
                    Button("Reset to Floating") {
                        withAnimation(.poyoluMorph) { model.toolbar = ToolbarConfig.standard }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Navigation Bar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDoneButton { dismiss() }
                }
            }
        }
    }

    /// The real island over drifting page colours, updating as you change it.
    private var preview: some View {
        ZStack(alignment: .bottom) {
            PageBackdrop(webTab: model.selectedWebTab, fallback: model.anyPageSnapshot())
            Island()
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .allowsHitTesting(false)
        }
        .frame(height: model.toolbar.layout == .twoRow ? 190 : 150)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .animation(.poyoluMorph, value: model.toolbar)
        .accessibilityElement()
        .accessibilityLabel("Toolbar preview")
    }

    private func siteSummary(_ bar: SiteBar) -> String {
        var parts: [String] = []
        if let tint = bar.tint { parts.append(tint ? "Site color" : "No site color") }
        if let shrink = bar.shrink { parts.append(shrink ? "Shrinks" : "Stays full size") }
        return parts.joined(separator: ", ")
    }

    private func row(_ entry: ToolbarConfig.Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind.symbol)
                .scaledFont(16, weight: .medium, relativeTo: .callout)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(entry.placement == .island ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.06)))
            Text(entry.kind.title)
            Spacer()
            if entry.kind.isLocked {
                Text("Bar")
                    .foregroundStyle(.secondary)
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Picker(entry.kind.title, selection: Binding(
                    get: { model.toolbar.placement(of: entry.kind) },
                    set: { placement in
                        withAnimation(.poyoluMorph) { model.toolbar.setPlacement(placement, for: entry.kind) }
                    })) {
                    ForEach(ToolbarPlacement.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
        }
        .opacity(entry.placement == .off ? 0.55 : 1)
    }
}
