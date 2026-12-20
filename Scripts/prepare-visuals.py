"""Instrument a throwaway simulator source tree. No test hooks in the IPA."""
from pathlib import Path
import subprocess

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
inject("PoyoluApp", "BrowserView()", """
            BrowserView()
                .dynamicTypeSize(ProcessInfo.processInfo.environment["CAPTURE"] == "large" ? .accessibility2 : .large)
                .task {
                    let screen = ProcessInfo.processInfo.environment["CAPTURE"]
                    try? await Task.sleep(for: .milliseconds(500))
                    switch screen {
                    case "settings", "large": model.isShowingSettings = true
                    case "privacy": model.settingsStart = .privacy; model.isShowingSettings = true
                    case "suggestions": model.focusAddressBar()
                    default: break
                    }
                    try? await Task.sleep(for: .seconds(3))
                    let signal = FileManager.default.temporaryDirectory.appendingPathComponent("ready")
                    try? Data("Screen ready\\n".utf8).write(to: signal)
                }
        """)
inject("Spotlight/SpotBrowser", ".sheet(isPresented: $showProtection)", """
        .task {
            let screen = ProcessInfo.processInfo.environment["CAPTURE"]
            try? await Task.sleep(for: .milliseconds(950))
            if screen == "shields" { showProtection = true }
            if screen == "suggestions" {
                for prefix in [">", ">s", ">se", ">set", "tab"] {
                    query = prefix
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        }
        .sheet(isPresented: $showProtection)""")
