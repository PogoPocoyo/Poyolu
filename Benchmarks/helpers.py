"""Run the page helpers in desktop WebKit before, after and with no helpers.
Usage on a Mac with Xcode: python3 Benchmarks/helpers.py <base> <revision>
"""
import json, statistics, subprocess, sys, tempfile, threading
from pathlib import Path
from navigation import Fixture, ROOT, PAGES, ThreadingHTTPServer

def read(rev, file):
    return subprocess.check_output(['git','show',rev+':Poyolu/'+file+'.swift'],cwd=ROOT,text=True)

def extract(code, name):
    return code.split('static let '+name+' = ')[1].split('#"""')[1].split('"""#')[0]

with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    for variant,rev in zip(['before','after'],sys.argv[1:]):
        source = read(rev,'PageScripts')
        interaction = extract(source,'interactions') if 'static let interactions =' in source else ''
        (work/(variant+'-resources.js')).write_text(interaction+extract(source,'pageObserver'))
        (work/(variant+'-cookies.js')).write_text(extract(read(rev,'PageTools'),'cookieBanners'))
    subprocess.run(['swiftc','-O','-parse-as-library',str(ROOT/'Benchmarks/PageHelpers.swift'),'-o','probe'],cwd=work,check=True)
    with ThreadingHTTPServer(('127.0.0.1',18753), Fixture) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        subprocess.run(['./probe'],cwd=work,check=True,timeout=340)
        server.shutdown()
    samples = json.loads((work/'helpers.json').read_text())
    for page in PAGES:
        for version in ['before','after','bare']:
            records = [r for r in samples if r['page']==page and r['version']==version]
            assert len(records)==36
            times = [r['total'] for r in records]
            commits = [r['commit'] for r in records]
            if page=='wait80':
                assert min(commits)>=80
            print('HELPERS',json.dumps(dict(page=page,version=version,median=statistics.median(times),
                commit=statistics.median(commits),times=times,commits=commits)))
