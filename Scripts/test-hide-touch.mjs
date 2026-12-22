// Run from any directory: node Scripts/test-hide-touch.mjs
// A DOM event contract fixture; not a substitute for a physical iPhone test.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source = readFileSync(new URL("../Poyolu/PageTools.swift", import.meta.url), "utf8");

const code = source.split('static let hideMode = #"""')[1].split('"""#')[0];
const listeners = new Map();
const messages = [];
const rect = { top: 10, left: 10, width: 100, height: 100 };
const create = tag => ({
  tagName: tag, style: {}, getBoundingClientRect: () => rect,
  addEventListener: (event, handler) => listeners.set(tag + event, handler),
  setAttribute() {}, remove() {},
});
const body = {};
const link = Object.assign(create("A"), { nodeType: 1, id: "article-link", parentElement: body });
const document = {
  body, documentElement: { appendChild() {} }, createElement: create,
  querySelector: selector => selector === "#article-link" ? link : null,
  querySelectorAll: () => [link],
  addEventListener: (event, handler) => listeners.set(event, handler),
  removeEventListener: event => listeners.delete(event),
};
const window = {};
new Function("window", "document", "innerWidth", "innerHeight", "CSS", "webkit",
  "requestAnimationFrame", "addEventListener", "removeEventListener", code)(
  window, document, 400, 700, { escape: value => value },
  { messageHandlers: { poyoluHide: { postMessage: value => messages.push(value) } } },
  callback => callback(), () => {}, () => {});
const event = (target, isTrusted = true) => ({
  target, isTrusted, defaultPrevented: false,
  preventDefault() { this.defaultPrevented = true; }, stopPropagation() {},
});
window.__poyoluHide.start("token");
const touch = event(link);
listeners.get("touchend")?.(touch);
assert.equal(touch.defaultPrevented, false, "preventDefault on touchend blocks WebKit's tap-generated click");
listeners.get("click")(event(link, false));
assert.equal(listeners.has("buttonclick"), false, "synthetic events must not select an item");
const click = event(link);
listeners.get("click")(click);
assert.equal(click.defaultPrevented, true, "a selected link must not navigate");
listeners.get("buttonclick")(event({}, false));
assert.equal(messages.length, 0, "synthetic confirmation must not persist a rule");
listeners.get("buttonclick")(event({}));
assert.deepEqual(messages.map(({nonce, selector}) => ({nonce, selector})),
  [{nonce: "token", selector: "#article-link"}]);
window.__poyoluHide.stop();
assert.equal(listeners.has("click"), false, "Done unregisters selection");
assert.equal(listeners.has("submit"), false, "Done restores form submission");
