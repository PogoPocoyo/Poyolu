import SwiftUI

/// Settings > Customize: the start page's background and what it shows,
/// the navigation bar, and the app's material.
struct CustomizeView: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage(StartLook.backgroundKey) private var background = StartBackground.haze.rawValue
    @AppStorage(StartLook.followTabKey) private var followTab = true
    @AppStorage(StartLook.paletteKey) private var palette = HazePalette.amber.rawValue
    @AppStorage(StartLook.grainKey) private var grain = true
    @AppStorage(StartLook.driftKey) private var drift = true
    @AppStorage(StartLook.welcomeKey) private var showsWelcome = true
    @AppStorage(StartLook.tabsStripKey) private var showsTabsStrip = false
    @AppStorage(PoyoluMaterial.storageKey) private var material = PoyoluMaterial.liquidGlass.rawValue
    @AppStorage(PageShots.enabledKey) private var pageSnapshots = true
    @AppStorage(StartLayout.columnsKey) private var columns = StartLayout.defaultColumns

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    ForEach(StartBackground.allCases) { option in
                        backgroundChoice(option)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            } header: {
                Text("Start Page Background")
            }

            if background == StartBackground.haze.rawValue {
                Section {
                    Toggle("Follow Current Tab", isOn: $followTab)
                    if !followTab {
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(HazePalette.allCases) { option in
                                    paletteSwatch(option)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .scrollIndicators(.hidden)
                    }
                    Toggle("Film Grain", isOn: $grain)
                    Toggle("Slow Drift", isOn: $drift)
                } header: {
                    Text("Haze")
                } footer: {
                    Text("Following the current tab takes the Haze's colour from the page you were last on.")
                }
            }

            Section {
                Toggle("Welcome Title", isOn: $showsWelcome)
                Toggle("Open Tabs", isOn: $showsTabsStrip)
            } header: {
                Text("Start Page")
            } footer: {
                Text("Open Tabs shows your other tabs as tilted cards drifting across the start page. Pull the start page down to reach your tabs and Settings.")
            }

            Section {
                Button {
                    model.isShowingToolbarCustomizer = true
                } label: {
                    LabeledContent("Navigation Bar") {
                        Text(model.toolbar.matchingPreset?.title ?? "Custom")
                    }
                }
                .foregroundStyle(.primary)
                Picker("Material", selection: $material) {
                    ForEach(PoyoluMaterial.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tab Columns")
                    Picker("Tab Columns", selection: $columns) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.vertical, 4)
                Toggle("Page Snapshots", isOn: $pageSnapshots)
                    .onChange(of: pageSnapshots) { _, on in
                        if !on { PageShots.shared.removeAll() }
                    }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Liquid Glass needs iOS 26. Earlier versions of iOS use Frosted. Page Snapshots keeps a picture of how each page looks, for your tab cards. Private tabs never save one.")
            }
        }
        .navigationTitle("Customize")
    }

    private func backgroundChoice(_ option: StartBackground) -> some View {
        let selected = background == option.rawValue
        return Button {
            withAnimation(.poyoluMorph) { background = option.rawValue }
        } label: {
            VStack(spacing: 8) {
                Group {
                    if option == .haze {
                        HazeBackdrop(colors: (HazePalette(rawValue: palette) ?? .amber).colors, grain: grain, drift: false)
                    } else {
                        SpotlightBackdrop()
                    }
                }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(selected ? Color.accentColor : Color.white.opacity(0.15), lineWidth: selected ? 3 : 1)
                }
                Text(option.title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
        }
        .buttonStyle(SinkButtonStyle())
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func paletteSwatch(_ option: HazePalette) -> some View {
        let selected = palette == option.rawValue
        return Button {
            palette = option.rawValue
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(Color(uiColor: option.colors.0).gradient)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(Color.white, lineWidth: selected ? 3 : 0).padding(-4))
                Text(option.title).font(.caption2)
            }
            .padding(4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
