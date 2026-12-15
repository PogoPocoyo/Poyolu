import SwiftUI
import PoyoluCore

struct SpotCustomSearchEditor: View {
    @Environment(BrowserModel.self) private var model
    @State private var draft = ""

    private var template: CustomSearchTemplate? { CustomSearchTemplate(draft) }
    private var isActive: Bool { model.settings.searchEngine == .custom }

    var body: some View {
        SpotGroup {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Custom search")
                        .font(.headline)
                    Spacer()
                    if isActive {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Spot.accent)
                            .accessibilityLabel("Selected")
                    }
                }
                TextField("https://example.com/search?q={query}", text: $draft)
                    .accessibilityLabel("Custom search URL")
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                Text("Use an HTTPS URL with {query} once in a parameter value. Your searches, including Private searches, go to this provider.")
                    .font(.footnote)
                    .foregroundStyle(Spot.secondary)
                if !draft.isEmpty && template == nil {
                    Text("Enter a valid HTTPS URL with a {query} placeholder.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button(isActive ? "Save URL" : "Use Custom Search", action: save)
                    .buttonStyle(.bordered)
                    .disabled(template == nil || (isActive && template?.value == model.settings.customSearchTemplate))
            }
            .padding(16)
        }
        .onAppear { draft = model.settings.customSearchTemplate ?? "" }
    }

    private func save() {
        guard let template else { return }
        model.updateSettings {
            $0.customSearchTemplate = template.value
            $0.searchEngine = .custom
        }
    }
}
