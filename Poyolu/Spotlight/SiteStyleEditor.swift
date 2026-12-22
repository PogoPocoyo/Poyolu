import SwiftUI

/// ··· > This Site > Custom Style: the person's own CSS for the site in
/// front, applied as they save and on every later visit.
struct SiteStyleEditor: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var css = ""
    @State private var loaded = false

    private static let examples: [(String, String)] = [
        ("Bigger text", "body { font-size: 112% !important; }"),
        ("Readable width", "main, article { max-width: 680px !important; margin: 0 auto !important; }"),
        ("No animations", "*, *::before, *::after { animation: none !important; transition: none !important; }"),
        ("Hide comments", "#comments, .comments, [id*=\"comment\"] { display: none !important; }")
    ]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Styles here apply only to \(model.selectedSite ?? "this site"). Add !important to override the site's own.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                TextEditor(text: $css)
                    .font(.system(size: 14, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
                    .overlay(alignment: .topLeading) {
                        if css.isEmpty {
                            Text("body { font-family: Georgia, serif !important; }")
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 18)
                                .allowsHitTesting(false)
                        }
                    }
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.examples, id: \.0) { example in
                            Button(example.0) {
                                css += (css.isEmpty || css.hasSuffix("\n") ? "" : "\n") + example.1 + "\n"
                            }
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .padding(16)
            .navigationTitle("Custom Style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setCustomCSSForSelectedSite(css)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                if !model.customCSSForSelectedSite.isEmpty {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Remove Custom Style", role: .destructive) {
                            model.setCustomCSSForSelectedSite("")
                            dismiss()
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            css = model.customCSSForSelectedSite
        }
    }
}
