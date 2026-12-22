import Foundation
import PoyoluCore
import SwiftUI

enum BrowserTool: String, Identifiable {
    case paste = "Smart paste"
    case sessions = "Session snapshots"
    var id: String { rawValue }
}

struct BrowserToolSheet: View {
    @Environment(BrowserModel.self) private var model
    let tool: BrowserTool

    var body: some View {
        NavigationStack {
            Group {
                switch tool {
                case .paste: PasteInspector()
                case .sessions: SessionList()
                }
            }
            .navigationTitle(tool.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { model.browserTool = nil }
                }
            }
        }
        .presentationDetents(tool == .paste ? [.medium, .large] : [.large])
    }
}

private struct SessionList: View {
    @Environment(BrowserModel.self) private var model
    @State private var sessions: [NamedSession] = []
    @State private var name = ""
    @State private var error: String?
    @State private var loaded = false
    @State private var pending: NamedSession?

    var body: some View {
        List {
            Section {
                TextField("Snapshot name", text: $name)
                Button("Save \(model.activeNormalTabs.count) tabs") {
                    guard let session = NamedSession(name: name, store: model.tabs,
                        profile: model.profiles.preferredID, assignments: model.spaces.assignment) else { return }
                    if save([session] + sessions) { name = "" }
                }
                .disabled(!loaded || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          model.activeNormalTabs.isEmpty)
            } footer: {
                Text("Saves normal tabs and Spaces for this profile on this device. Includes URLs and titles, excluding cookies and form entries. Snapshots remain until deleted here.")
            }
            if let error { Text(error).foregroundStyle(.red) }
            Section("Saved sessions") {
                ForEach(sessions) { session in
                    DisclosureGroup {
                        Button("Restore as additional tabs") {
                            model.restoreSession(session)
                            model.browserTool = nil
                        }
                        ForEach(session.snapshot.tabs, id: \.id) { tab in
                            Text(tab.url?.host ?? "Start page").lineLimit(1)
                        }
                        Button("Delete snapshot", role: .destructive) { pending = session }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(session.name)
                            Text("\(session.snapshot.tabs.count) tabs · \(session.date.formatted())")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if loaded && sessions.isEmpty { Text("No snapshots yet").foregroundStyle(.secondary) }
            }
        }
        .onAppear {
            do {
                sessions = try model.savedSessions()
                loaded = true
            } catch { self.error = "Couldn’t read saved sessions. No data was changed." }
        }
        .confirmationDialog("Delete this snapshot?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button("Delete \(item.name)", role: .destructive) {
                _ = save(sessions.filter { $0.id != item.id })
            }
        }
    }

    private func save(_ updated: [NamedSession]) -> Bool {
        do {
            try model.saveSessions(updated)
            sessions = updated
            error = nil
            return true
        } catch {
            self.error = "Couldn’t save session changes."
            return false
        }
    }
}

private struct PasteInspector: View {
    @Environment(BrowserModel.self) private var model
    @State private var input = ""
    @State private var expanded: [URL] = []
    @State private var lookup: URL?
    @State private var failure = false

    var body: some View {
        Form {
            Section {
                TextField("Link, tracking number or text", text: $input, axis: .vertical)
                    .lineLimit(1...4).autocorrectionDisabled().textInputAutocapitalization(.never)
                PasteButton(payloadType: String.self) { items in input = items.first ?? "" }
                if let current = model.selectedTab?.url {
                    Button("Inspect current address") { input = current.absoluteString }
                }
            } footer: {
                Text("Paste to inspect locally. Nothing is sent until you choose an action.")
            }
            if let intent = PasteIntent.classify(input) {
                switch intent {
                case .tracking(let text):
                    Section("Possible tracking number") {
                        Button("Search for parcel updates") { search("track parcel " + text) }
                        Button("Search as plain text") { search(text) }
                    }
                case .search(let text):
                    Button("Search with \(model.settings.searchEngine.displayName)") { search(text) }
                case .link(let url):
                    preview(url)
                }
            }
        }
        .onChange(of: input) { _, _ in
            expanded = []
            lookup = nil
            failure = false
        }
        .task(id: lookup) {
            guard let url = lookup else { return }
            let next = await ShortLinkRequest.destination(url)
            guard !Task.isCancelled, lookup == url else { return }
            lookup = nil
            if let next, next != url, !expanded.contains(next) {
                expanded.append(contentsOf: LinkPreview.chain(next))
            } else { failure = true }
        }
    }

    @ViewBuilder private func preview(_ initial: URL) -> some View {
        let chain = LinkPreview.chain(initial) + expanded
        if let last = chain.last {
            Section(chain.count == 1 ? "Link" : "Redirect preview") {
                ForEach(Array(chain.enumerated()), id: \.offset) { index, url in
                    VStack(alignment: .leading) {
                        Text("\(index + 1). \(url.host ?? "")").bold()
                        Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                if LinkPreview.shortener(last) && chain.count < 6 {
                    Button("Check \(last.host ?? "short link") online") { failure = false; lookup = last }
                        .disabled(lookup != nil)
                    if lookup != nil { ProgressView() }
                    if failure { Text("Couldn’t resolve this link. The destination may require a browser.") }
                }
            }
            Section {
                Button("Open \(last.host ?? "link")") { open(last) }
                Button("Copy destination") {
                    UIPasteboard.general.string = model.shareable(last).absoluteString
                    model.browserTool = nil
                }
                if chain.count > 1 { Button("Open original instead") { open(initial) } }
            } footer: {
                Text("Only recognised wrappers are decoded. An online check contacts the named shortener once without cookies. Sites may redirect again when opened.")
            }
        }
    }

    private func search(_ query: String) {
        open(model.settings.searchEngine.searchURL(for: query, customTemplate: model.settings.customSearchTemplate))
    }

    private func open(_ url: URL) {
        model.browserTool = nil
        model.load(url)
    }
}

private final class ShortLinkRequest: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func destination(_ url: URL) async -> URL? {
        guard LinkPreview.shortener(url) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config, delegate: ShortLinkRequest(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let raw = http.value(forHTTPHeaderField: "Location"),
              let target = URL(string: raw, relativeTo: url)?.absoluteURL,
              LinkPreview.valid(target) else { return nil }
        return target
    }
}
