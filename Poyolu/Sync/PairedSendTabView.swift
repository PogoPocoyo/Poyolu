import SwiftUI
import VisionKit

struct PairedSendTabView: View {
    @Environment(PairedSendTab.self) private var transfer
    @Environment(BrowserModel.self) private var browser
    @State private var code = ""
    @State private var scanner = false

    var body: some View {
        Form {
            Section {
                if transfer.paired {
                    LabeledContent("Arch PC", value: transfer.desktop)
                    if transfer.pending > 0 {
                        LabeledContent("Queued for PC", value: String(transfer.pending))
                    }
                    Button("Refresh") { Task { await transfer.refresh() } }.disabled(transfer.busy)
                    Button("Disconnect This iPhone", role: .destructive) { transfer.disconnect() }
                        .disabled(transfer.busy)
                } else {
                    SecureField("Pairing link", text: $code)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                        Button("Scan Pairing QR Code", systemImage: "qrcode.viewfinder") { scanner = true }
                            .disabled(transfer.busy)
                    }
                    Button("Pair over Tailscale") { pair(code) }
                        .disabled(code.isEmpty || transfer.busy)
                }
                if transfer.busy { ProgressView() }
                if let status = transfer.status { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text("Links travel only between Poyolu and your desktop helper over Tailscale. The PC must be awake to deliver. Private tabs are never sent.")
            }
            if transfer.paired {
                Section("From Zen") {
                    if transfer.inbox.isEmpty { Text("No links yet.").foregroundStyle(.secondary) }
                    ForEach(transfer.inbox) { link in
                        Button {
                            browser.openSyncedURL(link.url)
                            browser.isShowingPairedInbox = false
                            browser.isShowingSettings = false
                            Task { _ = await transfer.dismiss(link) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(link.title.isEmpty ? link.url.host ?? "Web link" : link.title)
                                Text(link.url.absoluteString).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(transfer.busy)
                        .swipeActions {
                            Button("Dismiss", role: .destructive) {
                                Task { _ = await transfer.dismiss(link) }
                            }
                            .disabled(transfer.busy)
                        }
                    }
                }
            }
        }
        .navigationTitle("Send Tab")
        .task { await transfer.refresh() }
        .refreshable { await transfer.refresh() }
        .sheet(isPresented: $scanner) {
            NavigationStack {
                SendTabQRScanner { result in
                    scanner = false
                    if let result { pair(result) }
                }
                .navigationTitle("Scan Pairing Code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanner = false } } }
            }
        }
    }

    private func pair(_ value: String) {
        Task {
            if await transfer.pair(value) {
                code = ""
                await transfer.refresh()
            }
        }
    }
}

private struct SendTabQRScanner: UIViewControllerRepresentable {
    let found: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let view = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                             qualityLevel: .balanced, recognizesMultipleItems: false,
                                             isHighlightingEnabled: true)
        view.delegate = context.coordinator
        Task { @MainActor in
            do { try view.startScanning() }
            catch { context.coordinator.finish(nil) }
        }
        return view
    }
    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ uiViewController: DataScannerViewController, coordinator: Coordinator) {
        uiViewController.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String?) -> Void
        private var finished = false
        init(found: @escaping (String?) -> Void) { self.found = found }
        func finish(_ value: String?) {
            guard !finished else { return }
            finished = true
            found(value)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                    dataScanner.stopScanning()
                    finish(payload)
                    return
                }
            }
        }
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(nil)
        }
    }
}
