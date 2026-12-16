const fs = require('node:fs');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const source = fs.readFileSync(require('node:path').join(__dirname, '../Poyolu/PrivacySignals.swift'), 'utf8');
const [gpc, referrers] = [...source.matchAll(/#"""([\s\S]*?)"""#/g)].map(x => x[1]);
class Navigator {}
const navigator = new Navigator();
vm.runInNewContext(gpc, { Navigator, navigator });
assert.equal(navigator.globalPrivacyControl, true);
const listeners = {};
class Anchor {
  constructor(href, policy = '', rel = '') {
    this.href = href;
    this.referrerPolicy = policy;
    this.relList = { contains: value => rel.split(' ').includes(value) };
  }
  hasAttribute(key) { return key === 'href'; }
}
const document = { baseURI: 'https://one.test/page', querySelectorAll: () => [] };
vm.runInNewContext(referrers, {
  addEventListener: (event, cb) => { listeners[event] = cb; },
  HTMLAnchorElement: Anchor, HTMLAreaElement: class {}, URL, document,
  location: new URL(document.baseURI)
});
function policy(href, trusted = true, policy = '', rel = '') {
  const target = new Anchor(href, policy, rel);
  listeners.click({ isTrusted: trusted, composedPath: () => [{}, target] });
  return target.referrerPolicy;
}
assert.equal(policy('https://two.test/target'), 'no-referrer');
assert.equal(policy('https://one.test/target'), '');
assert.equal(policy('/same'), '');
assert.equal(policy('mailto:user@example.test'), '');
assert.equal(policy('https://two.test', false), '');
assert.equal(policy('https://two.test', true, 'same-origin'), 'same-origin');
assert.equal(policy('https://two.test', true, '', 'noreferrer'), '');
assert.ok(listeners.auxclick);
console.log('Privacy signal runtime checks passed.');
