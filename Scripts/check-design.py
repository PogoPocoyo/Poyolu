"""Offline guards for shared SwiftUI components, plus a release-mode search benchmark."""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

def read(file):
    return Path("Poyolu", file + ".swift").read_text()

def require(ok, message):
    if not ok:
        raise SystemExit(message)

style = read("Spotlight/SpotStyle")
search = read("Spotlight/SuggestionPanel")
browser = read("Spotlight/SpotBrowser")
system = read("Design/DesignSystem")
settings = read("Spotlight/SpotSettings")
glass = read("Design/Glass")
shield = read("Privacy/ShieldControl")
dashboard = read("ProtectionDashboard")
for page in Path("Poyolu").rglob("*.swift"):
    if page.as_posix() != "Poyolu/Design/Glass.swift":
        require(not re.search(r'\.glassEffect\s*\(', page.read_text()), f"Route {page} through PoyoluGlass")
for key, minimum in [('touch',44),('rowHeight',44),('section',12),('caption',4)]:
    match = re.search(rf'static let {key}: CGFloat = ([\d.]+)',system)
    require(match and float(match[1])>=minimum, f"Check minimum {key} spacing")
for view, token in [(shield,'PoyoluSpacing.touch'),(style,'PoyoluSpacing.rowHeight'),(settings,'PoyoluSpacing.screen'),
                    (search,'PoyoluSpacing.row'),(dashboard,'SpotToggleRow'),(glass,'accessibilityReduceTransparency')]:
    require(token in view, f"Restore shared interface behavior for {token}")
require('PoyoluMotion.result' in search and 'value: ids' in search and '.id(query)' not in browser+search,
        'Search results must animate by stable identity')
require('historyTerm == needle' in browser and '!isPrivate' in browser and 'lookup.cancel()' in browser,
        'Keep history private and cancel obsolete lookups')
require('ScaledMetric' in search and 'dynamicTypeSize' in style, 'Preserve text scaling')
for view in (search,shield,dashboard):
    require('accessibilityReduceMotion' in view and 'poyoluLowPower' in view, 'Missing motion or power policy')
    require('.repeatForever(' not in view, 'Unbounded animation on a floating surface')
for animation in ['press','insert','remove','rearrange','resize','present','dismiss']:
    duration = re.search(rf'static let {animation} = Animation\.\w+\(duration: ([\d.]+)',system)
    require(duration and 0.08<=float(duration[1])<=0.4,f"Review {animation} duration")
commands = re.findall(r'add\("[^"]+", "([^"]+)"\)',browser.split('private func commandRows')[1].split('private var suggestionRows')[0])
require(len(commands)>5 and len(commands)==len(set(commands)), "Duplicate command identities")
print("Shared surfaces, hit targets, accessibility, bounded motion and result identity checks passed.")

if '--benchmark' in sys.argv:
    # Compile the app's actual Foundation-only index, keeping SwiftUI out of
    # the measurement. The baseline repeats the previous per-query folding.
    pane = settings[settings.index("enum SettingsPane:"):settings.index("enum SettingsAppearance")]
    index = settings[settings.index("struct SettingsIndex {"):settings.index("private struct SettingsSearchResults")]
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory)
        (path / "main.swift").write_text("import Foundation\n"+pane+index+Path("Benchmarks/SettingsSearch.swift").read_text())
        subprocess.run(["swiftc","-O",path/"main.swift","-o",path/"search"],check=True)
        subprocess.run([path/"search"],check=True)
