import SwiftUI

/// Customize Toolbar: presets, rows, glass, what the address shows, and
/// where each control goes (island, menu or off), with a live preview.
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
                                withAnimation(.poyoluMorph) { model.toolbar = ToolbarConfig.preset(preset) }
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
            .navigationTitle("Customize Toolbar")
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
                Text("Island")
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
