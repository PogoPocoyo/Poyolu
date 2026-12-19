"""Build and exercise Poyolu in a disposable iOS simulator. Requires Xcode and Python 3.
Run on a clean checkout with python3 Benchmarks/navigation.py REVISION [REVISION...].
Only temporary copies contain the probe. No network requests to filter publishers.
"""
import csv, json, shutil, statistics, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = 'com.pogopocoyo.Poyolu'
FEED = ('<article class="item"><h2>News</h2><p>A <b>small</b> item.</p></article>' * 1600)
PAGES = {name: ('<!doctype html><meta name="viewport" content="width=device-width">'
                f'<title>{name}</title><main>{body}</main>').encode()
         for name, body in [('tiny', 'Ready'), ('feed', FEED), ('wait80', 'Ready')]}

class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        name = self.path.split('/')[1]
        if name not in PAGES:
            return self.send_error(404)
        if name == 'wait80':
            start = time.perf_counter()
            time.sleep(.080)
            assert time.perf_counter() - start >= .080
        self.send_response(200)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(PAGES[name])))
        self.end_headers()
        self.wfile.write(PAGES[name])

def sim(*args):
    return subprocess.check_output(['xcrun','simctl',*args], text=True,timeout=240).strip()

def build(rev, work, udid):
    src = work / 'src'
    src.mkdir(parents=True)
    archive = work/'source.tar'
    subprocess.run(['git','archive','--format=tar','-o',str(archive),rev], cwd=ROOT, check=True)
    subprocess.run(['tar','-xf',str(archive),'-C',str(src)], check=True)
    swift = src / 'Poyolu' / 'BrowserModel.swift'
    code = swift.read_text()
    for signature, line in [
        ('func windowDidAppear() {', 'NavigationProbe.begin(self)'),
        ('func webTabDidFinishLoad(_ webTab: WebTab) {', 'NavigationProbe.finished(self, webTab)')]:
        assert code.count(signature) == 1
        code = code.replace(signature, signature + '\n        ' + line)
    update = 'if settings.contentBlocking, blocker.needsUpdate(enabled: lists) {'
    assert code.count(update) == 1
    swift.write_text(code.replace(update, 'if false {'))
    shutil.copy(ROOT/'Benchmarks/NavigationProbe.swift', swift.parent)
    def inject(file, source, replacement):
        target = swift.parent / file
        text = target.read_text()
        assert source in text, source
        target.write_text(text.replace(source, replacement))
    inject('PoyoluApp.swift', 'PerformanceLog.shared.mark(.appInit)',
           'UserDefaults.standard.set(false, forKey: StartLook.driftKey)\n        PerformanceLog.shared.mark(.appInit)')
    inject('Design/DriftBackground.swift', 'buffer.present(drawable)',
           'NavigationProbe.driftFrames += 1\n        buffer.present(drawable)')
    inject('WebTab.swift', 'webView.takeSnapshot(with: configuration)',
           'NavigationProbe.snapshots += 1\n        webView.takeSnapshot(with: configuration)')
    print('Building',rev,flush=True)
    subprocess.run(['xcodebuild','-quiet','-project','Poyolu.xcodeproj','-scheme','Poyolu',
        '-configuration','Release','-destination','platform=iOS Simulator,id='+udid,
        '-derivedDataPath', str(work/'dd'), 'CODE_SIGNING_ALLOWED=NO', 'ONLY_ACTIVE_ARCH=YES',
        'build'], cwd=src, check=True, timeout=660)
    return work/'dd/Build/Products/Release-iphonesimulator/Poyolu.app'

def measure(udid, app, rev, count, repeat):
    sim('install',udid,str(app))
    data = Path(sim('get_app_container',udid,BUNDLE,'data'))
    folder = data / 'Library/Application Support/Poyolu/FilterLists'
    folder.mkdir(parents=True,exist_ok=True)
    if count:
        (folder/'easylist.txt').write_text('||blocked.example^\n' + ''.join(
            f'd{i}.example##+js(set, sample, true)\n' for i in range(count)))
    result = data / 'Documents/navigation.csv'
    print('Running',rev,count,repeat,sim('launch',udid,BUNDLE),flush=True)
    status = data / 'Documents/probe-status.txt'
    for _ in range(180):
        if result.exists():
            break
        time.sleep(.5)
    else:
        print('Probe status', status.read_text() if status.exists() else 'no status')
        print('Sandbox files', [p.name for p in folder.glob('*')])
        raise RuntimeError('No result within 90 s')
    print('WORK',rev,count,repeat,status.read_text(),flush=True)
    rows = list(csv.reader(result.read_text().splitlines()))
    assert len(rows) == 36
    for kind in PAGES:
        times = [float(t) for k,_,t in rows if k == kind]
        assert len(times)==12 and (kind!='wait80' or min(times)>=80)
        print('RESULT',json.dumps(dict(rev=rev, filters=count, run=repeat, page=kind,
            median_ms=statistics.median(times), raw_ms=times)), flush=True)
    sim('terminate',udid,BUNDLE)
    sim('uninstall',udid,BUNDLE)

def main(revs):
    server = ThreadingHTTPServer(('127.0.0.1',18753), Fixture)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    devices = json.loads(sim('list','devices','available','-j'))['devices']
    phones = [(runtime, p) for runtime, entries in devices.items() if '.iOS-' in runtime
              for p in entries if p['name'].startswith('iPhone')]
    runtime, phone = max(phones, key=lambda x:(x[0], 'Pro' in x[1]['name']))
    print('Using',runtime,phone['name'],flush=True)
    udid = sim('create','PoyoluNavigation',phone['deviceTypeIdentifier'],runtime)
    try:
        sim('boot',udid)
        with tempfile.TemporaryDirectory() as temp:
            apps = {rev:build(rev,Path(temp)/str(i),udid) for i,rev in enumerate(revs)}
            sim('bootstatus',udid,'-b')
            for count in [0,5000]:
                for i,order in enumerate([revs,revs[::-1]]):
                    for rev in order:
                        measure(udid, apps[rev], rev, count, i)
    finally:
        subprocess.run(['xcrun','simctl','delete',udid])
        server.shutdown()

if __name__ == '__main__':
    main(sys.argv[1:] or ['HEAD'])
