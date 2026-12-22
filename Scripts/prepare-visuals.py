"""Instrument a throwaway simulator source tree. No test hooks in the IPA."""
from pathlib import Path

if (Path.cwd() / ".git").exists():
    raise SystemExit("Only run in a temporary git archive")
def inject(file, old, new):
    path = Path("Poyolu", file + ".swift")
    src = path.read_text()
    assert src.count(old) == 1, (file, old)
    path.write_text(src.replace(old, new))

inject("BrowserModel", "Task { await self.startBlocking() }", "// No filter downloads in screenshot fixtures")
inject("PoyoluApp", "DriftGPU.prewarm()", """
        UserDefaults.standard.set(false, forKey: StartLook.grainKey)
        UserDefaults.standard.set(false, forKey: StartLook.driftKey)
        """)
Path("Poyolu/SimulatorCapture.swift").write_text(Path("Scripts/SimulatorCapture.swift").read_text())
inject("PoyoluApp", "BrowserView()", """
            BrowserView()
                .dynamicTypeSize(ProcessInfo.processInfo.environment["CAPTURE"] == "large" ? .accessibility2 : .large)
                .task { await SimulatorCapture.run(model) }
        """)
inject("Spotlight/SpotBrowser", ".sheet(isPresented: $showProtection)", """
        .task {
            let screen = ProcessInfo.processInfo.environment["CAPTURE"]
            try? await Task.sleep(for: .milliseconds(950))
            if screen == "shields" { showProtection = true }
            if screen == "typing" {
                query = "tab"
                try? await Task.sleep(for: .seconds(1))
                guard await SimulatorCapture.waitForVideo() else { return }
                for prefix in [">", ">s", ">se", ">set", "tab", "2+2", "p", "pr", "priv", "tab"] {
                    query = prefix
                    try? await Task.sleep(for: .milliseconds(320))
                }
                try? await Task.sleep(for: .milliseconds(500))
                SimulatorCapture.signal("ready", String(format: "%.2f", searchRect.minY))
            }
            if screen == "suggestions" {
                for prefix in [">", ">s", ">se", ">set", "tab"] {
                    query = prefix
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        }
        .sheet(isPresented: $showProtection)""")

inject("Spotlight/SpotProfilesSettings", "        .popover(isPresented: $expanded)", """
        .task {
            guard style == .row, ProcessInfo.processInfo.environment["CAPTURE"] == "profiles" else { return }
            try? await Task.sleep(for: .milliseconds(650))
            expanded = true
        }
        .popover(isPresented: $expanded)""")
inject("DownloadManager", "    func publicFile(_ url: URL) {", """
    func seedVisualFixtures() {
        func item(_ name: String, _ phase: TransferPhase?, _ state: DownloadState) {
            var file = DownloadRecord(filename: name, sourceURL: URL(string: "https://example.org/file"),
                                      bytes: 4300000, startedAt: .now, state: state)
            file.transfer = phase
            file.engine = .direct
            if state == .failed { file.reason = "Transfer interrupted" }
            if phase == .running {
                activeProgress[file.id] = 0.58
                details[file.id] = Readout(size: "58 MB of 100 MB", status: "58 MB of 100 MB · 3 MB/s · ~14s left", sampledAt: ProcessInfo.processInfo.systemUptime)
            }
            list.add(file, mode: .normal)
        }
        item("Field guide.pdf", nil, .finished)
        item("Trail notes.txt", nil, .failed)
        item("Archive.zip", .paused, .inProgress)
        item("Coastline.mov", .running, .inProgress)
    }

    func publicFile(_ url: URL) {""")
