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
  const snapshot = run('collect', 'accepted');
  check(JSON.stringify(snapshot.segments) === JSON.stringify(
    ['Hola Mundo', 'Texto anterior', 'Buenas tardes', 'Texto inferior']),
    'collect visible text, including below viewport, but not forms or excluded nodes');
  document.getElementById('updated').textContent = 'App updated';
  const replacements = ['<b>Hi</b>', 'Changed', 'Good afternoon', 'Lower text'];
  check(run('apply', 'old-token', replacements) === 0, 'reject stale request token');
  location.hash = 'new';
  check(run('apply', 'accepted', replacements) === 0, 'reject stale location');
  history.replaceState(null, '', location.href.split('#')[0]);
  check(run('apply', 'accepted', replacements) === 3, 'skip stale text nodes and translate valid ones');
  check(document.querySelector('h1').textContent === ' <b>Hi</b> ' && !document.querySelector('h1 b'), 'keep whitespace and do not parse markup');
  check(document.querySelector('input').value === 'credential', 'do not change credentials');
  check(document.querySelector('#updated').textContent === 'App updated', 'leave changed text alone');
  check(run('restore', 'accepted') && document.querySelector('h1').textContent === ' Hola Mundo ', 'restore unchanged original text');
  check(run('restore', 'accepted') === false, 'clear restored state');
  const cached = run('collect', 'cached');
  run('apply', 'cached', cached.segments.map(() => 'Test'));
  window.dispatchEvent(new Event('pagehide'));
  check(document.querySelector('h1').textContent === ' Hola Mundo ' && !globalThis.poyoluTranslation, 'restore before back-forward cache');
  document.getElementById('large').textContent = 'a'.repeat(5001);
  check(run('collect', 'over-cap').tooLarge, 'reject pages over size cap');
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
        child.kill();
        fs.rmSync(dir, {recursive: true, force: true});
    }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
