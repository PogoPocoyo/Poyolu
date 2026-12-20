// Run with CHROME_BIN set to a Chromium executable. Exercise the embedded
// helpers with real mutation records, layout and DOM selectors, offline.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { pathToFileURL } = require('node:url');

function embedded(file, name) {
    const swift = fs.readFileSync(path.join(__dirname, '../Poyolu', file + '.swift'), 'utf8');
    const marker = 'static let ' + name + ' = ';
    const raw = swift.split(marker)[1].split('#"""')[1].split('"""#')[0];
    new Function(raw);
    return raw;
}
const interactions = embedded('PageScripts', 'interactions');
const observer = embedded('PageScripts', 'pageObserver');
const banners = embedded('PageTools', 'cookieBanners');
const protection = embedded('Scriptlets', 'runtime')
    .replace('__POYOLU_EXPECTED_URL__', 'location.href')
    .replace('__POYOLU_INVOCATIONS__', JSON.stringify([
        {name:'poyolu-text', args:['.card span','Sponsored','1']},
        {name:'remove-attr', args:['data-ad','.card']},
        {name:'adblock-defuser', args:[]}
    ]));
const fixture = `<!doctype html><html><body>
<div id="result">WAIT</div><div id="feed"></div>
<script>
(async () => {
    const check = (ok, message) => { if (!ok) throw Error(message); };
    const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
    const batches = [], idle = [];
    window.requestIdleCallback = callback => idle.push(callback);
    window.webkit = {messageHandlers: {poyoluResources: {postMessage: rows => batches.push(rows)}}};
    const add = (index, parent = document.body) => {
        const link = document.createElement('link');
        link.href = 'https://example.invalid/item/' + index;
        parent.appendChild(link);
        return link;
    };
    add(0); add(0);
    ${interactions}
    window.dispatchEvent(new Event('pointerdown'));
    check(window.__poyoluLastInteraction > 0 && idle.length === 0, 'interaction-only mode');
    ${observer}
    ${banners}
    check(!batches.length, 'initial counting must yield');
    await delay(10);
    for (const callback of idle.splice(0)) callback();
    const docQuery = document.querySelectorAll.bind(document);
    let documentScans = 0;
    document.querySelectorAll = selector => { documentScans++; return docQuery(selector); };
    const feed = document.getElementById('feed');
    // Exercise both a burst of individual appends and a single fragment.
    // A consent dialog also arrives in this window, outside the feed.
    let feedScans = 0;
    const feedQuery = feed.querySelectorAll.bind(feed);
    feed.querySelectorAll = selector => { feedScans++; return feedQuery(selector); };
    for (let i = 0; i < 512; i++) feed.append(document.createElement('span'));
    await delay(300);
    check(feedScans === 1 && documentScans === 0, 'individual appends stay scoped to the feed');
    const box = document.createElement('div');
    box.setAttribute('role','dialog');
    box.innerHTML = 'Cookie consent <button>Accept all</button>';
    document.body.append(box);
    const fragment = document.createDocumentFragment();
    for (let i = 0; i < 512; i++) fragment.append(document.createElement('span'));
    const banner = document.createElement('div');
    banner.id = 'onetrust-banner-sdk';
    banner.textContent = 'Cookie notice';
    fragment.append(banner);
    feed.append(fragment);
    let accepted = 0, rejected = 0;
    box.firstElementChild.onclick = () => accepted++;
    await delay(300);
    check(feedScans === 2 && documentScans === 0, 'fragment stays scoped to the feed');
    check(banner.style.display === 'none', 'banner at end of fragment handled');
    const reject = document.createElement('button');
    reject.textContent = 'Reject all';
    reject.onclick = () => rejected++;
    box.append(reject);
    const item = add(1);
    item.href = 'https://example.invalid/item/2';
    await delay(650);
    check(rejected === 1 && !accepted, 'late consent button');
    check(documentScans === 0, 'small changes must not rescan the document');
    check(batches.flat().filter(x => x.u.endsWith('/0')).length === 1, 'de-duplicate');
    check(batches.flat().some(x => x.u.endsWith('/2')), 'attribute changes');
    const bulk = document.createElement('div');
    for (let i = 3; i <= 3200; i++) add(i, bulk);
    document.body.append(bulk);
    await delay(1100);
    check(batches.flat().length === 1200, 'hard limit on URL collection');
    add(5000);
    await delay(850);
    check(batches.flat().length === 1200, 'observer disconnected');
    ${protection}
    documentScans = 0;
    const cards = document.createElement('div');
    document.body.append(cards);
    await delay(350);
    for (let i = 0; i < 100; i++) {
        cards.insertAdjacentHTML('beforeend', '<div data-ad="1" class="card"><span>Sponsored</span></div>');
    }
    cards.insertAdjacentHTML('beforeend', '<div class="card"><span>Editorial</span></div>');
    await delay(500);
    check(cards.querySelectorAll('[data-ad]').length === 0, 'attribute removal');
    check(cards.firstElementChild.style.display === 'none', 'sponsored card hidden');
    check(cards.lastElementChild.style.display === '', 'editorial card retained');
    check(typeof window.blockAdBlock.check === 'function', 'detector shim');
    check(documentScans === 0, 'scriptlets stayed in the changed subtree');
    document.querySelector('#result').textContent = 'PASS';
})().catch(e => document.querySelector('#result').textContent = String(e));
</script></body></html>`;
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'poyolu-observers-'));
try {
    const file = path.join(dir, 'fixture.html');
    fs.writeFileSync(file, fixture);
    const run = spawnSync(process.env.CHROME_BIN || 'chromium',
        ['--headless', '--disable-gpu', '--disable-background-networking',
         '--user-data-dir=' + path.join(dir, 'profile'), '--virtual-time-budget=8000',
         '--dump-dom', pathToFileURL(file).href], {encoding:'utf8', timeout:30000});
    if (run.error) throw run.error;
    assert.equal(run.status, 0, run.stderr);
    assert.equal(run.stdout.match(/<div id="result">([^<]+)</)?.[1], 'PASS');
    console.log('PASS: interaction, idle work, consent, two 512-item feed updates without rescanning the document, resource de-duplication 1200 URL limit, dynamic protection and scoped scriptlets');
} finally {
    fs.rmSync(dir, {recursive:true, force:true, maxRetries:10, retryDelay:100});
}
