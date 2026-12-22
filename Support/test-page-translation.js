/* Run with node Support/test-page-translation.js (requires Chromium).
 * Exercises the actual embedded scripts in a DOM, with mocked translated text. */
const assert = require('node:assert/strict');
const {spawn} = require('node:child_process');
const {setTimeout: pause} = require('node:timers/promises');
const {pathToFileURL} = require('node:url');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../Poyolu/PageTranslationScripts.swift'), 'utf8');
const scripts = Object.fromEntries([...source.matchAll(/static let (\w+) = #"""\s*([\s\S]*?)\s*"""#/g)]
    .map(match => [match[1], match[2]]));
const fixture = `<!doctype html><html><body>
<h1 id="heading"> Hola Mundo </h1><p id="updated">Texto anterior</p>
<p id="another">Buenas tardes</p><p style="margin-top: 1500px">Texto inferior</p>
<form><label>Texto privado</label><input type="password" value="credential"></form>
<div contenteditable>Contenido del usuario</div><div role="textbox">Edición</div>
<span style="display:none">Invisible</span><span aria-hidden="true">Oculto</span>
<span translate="no">Marca</span><div id="large"></div><output id="result"></output>
<script>
const sources = ${JSON.stringify(scripts)};
const run = (name, token, replacements) => new Function('token', 'replacements', sources[name])(token, replacements);
const check = (condition, message) => { if (!condition) throw Error(message); };
try {
  check(run('collect', 'accepted'), 'initialize translation');
  const snapshot = run('next', 'accepted');
  check(JSON.stringify(snapshot.segments) === JSON.stringify(
    ['Hola Mundo', 'Texto anterior', 'Buenas tardes', 'Texto inferior']),
    'collect visible text, including below viewport, but not forms or excluded nodes');
  document.getElementById('updated').textContent = 'App updated';
  const replacements = ['<b>Hi</b>', 'Changed', 'Good afternoon', 'Lower text'];
  check(run('apply', 'old-token', replacements) === null, 'reject stale request token');
  location.hash = 'new';
  check(run('apply', 'accepted', replacements) === null, 'reject stale location');
  history.replaceState(null, '', location.href.split('#')[0]);
  check(run('apply', 'accepted', replacements)?.written === 3, 'skip stale text nodes and translate valid ones');
  check(document.querySelector('h1').textContent === ' <b>Hi</b> ' && !document.querySelector('h1 b'), 'keep whitespace and do not parse markup');
  check(document.querySelector('input').value === 'credential', 'do not change credentials');
  check(document.querySelector('#updated').textContent === 'App updated', 'leave changed text alone');
  check(run('restore', 'accepted') && document.querySelector('h1').textContent === ' Hola Mundo ', 'restore unchanged original text');
  check(run('restore', 'accepted') === false, 'clear restored state');
  run('collect', 'cached');
  const cached = run('next', 'cached');
  run('apply', 'cached', cached.segments.map(() => 'Test'));
  window.dispatchEvent(new Event('pagehide'));
  check(document.querySelector('h1').textContent === ' Hola Mundo ' && !globalThis.poyoluTranslation, 'restore before back-forward cache');
  const large = document.getElementById('large');
  const hidden = document.createElement('div');
  hidden.hidden = true;
  const excluded = document.createDocumentFragment();
  for (let i = 0; i < 30001; i++) {
    const item = document.createElement('span');
    item.textContent = 'Oculto';
    excluded.append(item);
  }
  hidden.append(excluded);
  large.before(hidden);
  const copy = 'Mostly Spanish phrase 😀 '.repeat(450);
  large.append(document.createTextNode(copy));
  const row = 'Texto largo de ejemplo '.repeat(6);
  for (let i = 0; i < 1250; i++) {
    const p = document.createElement('p');
    p.textContent = row;
    large.append(p);
  }
  run('collect', 'over-cap');
  let done, batches = 0, written = 0;
  do {
    const batch = run('next', 'over-cap');
    check(batch && batch.segments.every(part => part.length <= 1800 && !/[\\uD800-\\uDBFF]$/.test(part)), 'segments are bounded and keep surrogate pairs');
    if (batch.segments.length) {
      written += run('apply', 'over-cap', batch.segments.map(part => part.toUpperCase())).written;
      batches++;
    }
    done = batch.done;
  } while (!done && batches < 100);
  check(done && batches > 20 && written >= 1251, 'translate well beyond all old text-size limits');
  check(large.firstChild.textContent === copy.toUpperCase() && large.lastChild.textContent === row.toUpperCase(), 'translate both long individual nodes and the last part of the page');
  location.hash = 'cancel';
  check(run('restore', 'over-cap') && large.firstChild.textContent === copy && large.lastChild.textContent === row, 'restore every batch on cancellation even after same-document URL change');
  document.getElementById('result').textContent = 'PASS: Page translation checks';
} catch (error) {
  document.getElementById('result').textContent = 'FAIL: ' + error;
}
</script></body></html>`;
async function main() {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'poyolu-translation-'));
    const file = path.join(dir, 'translation.html');
    fs.writeFileSync(file, fixture);
    const child = spawn(process.env.CHROME_BIN || 'chromium', [
        '--no-sandbox', '--headless', '--disable-gpu', '--disable-dev-shm-usage', '--disable-background-networking',
        '--remote-debugging-port=0', '--user-data-dir=' + path.join(dir, 'profile'),
        pathToFileURL(file).href
    ], {stdio: ['ignore', 'ignore', 'pipe']});
    const closed = new Promise(resolve => child.once('close', resolve));
    let diagnostics = '';
    child.stderr.on('data', data => diagnostics += data);
    let launchError;
    child.on('error', error => launchError = error);
    let socket;
    try {
        for (let i = 0; i < 100; i++) {
            if (launchError) throw launchError;
            if (child.exitCode !== null) throw Error(diagnostics);
            const endpoint = diagnostics.match(/DevTools listening on ws:\/\/([^/]+)/)?.[1];
            if (endpoint) {
                const tabs = await (await fetch('http://' + endpoint + '/json/list')).json();
                const tab = tabs.find(tab => tab.url === pathToFileURL(file).href);
                if (tab) {
                    socket = new WebSocket(tab.webSocketDebuggerUrl);
                    break;
                }
            }
            await pause(100);
        }
        assert(socket, 'Chromium fixture did not start: ' + diagnostics);
        const result = await new Promise((resolve, reject) => {
            const timer = setTimeout(() => reject(Error('Chromium fixture timed out')), 15000);
            socket.addEventListener('open', () => socket.send(JSON.stringify({
                id: 1, method: 'Runtime.evaluate', params: {
                    expression: 'new Promise(resolve => { function read() { const value = document.querySelector("#result")?.textContent; if (value) resolve(value); else setTimeout(read, 20); } read(); })',
                    awaitPromise: true, returnByValue: true
                }
            })));
            socket.addEventListener('message', event => {
                const response = JSON.parse(event.data);
                if (response.id !== 1) return;
                clearTimeout(timer);
                resolve(response.result?.result?.value ?? JSON.stringify(response));
            });
        });
        assert.equal(result, 'PASS: Page translation checks');
        console.log(result);
    } finally {
        socket?.close();
        // Chrome flushes its profile during shutdown. Wait for its pipes to
        // close before removing the tree or its helpers can recreate files.
        if (child.pid && child.exitCode === null && child.signalCode === null) {
            child.kill();
            const force = setTimeout(() => child.kill('SIGKILL'), 5000);
            try { await closed; } finally { clearTimeout(force); }
        }
        await fs.promises.rm(dir, {recursive: true, force: true, maxRetries: 10, retryDelay: 100});
    }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
