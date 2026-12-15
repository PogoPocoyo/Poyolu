// Run from the repository root: node Support/test-blocker-runtime.js
// Check the bundled script itself, without networking or a live website.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const source = fs.readFileSync("Poyolu/Scriptlets.swift", "utf8");
const runtime = source.match(/static let runtime = #"""\n([\s\S]*?)\n    """#/)[1];
const js = runtime.replace("__POYOLU_EXPECTED_URL__", '"https://fixture.example/ad-supported?x=1"')
  .replace("__POYOLU_INVOCATIONS__", '[{"name":"set-constant","args":["fixtureFlag","true"]}]');

function execute(href) {
  let context = { URL, location: { href } };
  context.window = context;
  vm.runInNewContext(js, context);
  return context.fixtureFlag;
}

assert.equal(execute("https://fixture.example/ad-supported?x=1"), true);
assert.equal(execute("https://fixture.example/ad-supported?x=1#section"), true);
assert.equal(execute("https://fixture.example/login"), undefined);
assert.equal(execute("https://fixture.example/ad-supported?x=2"), undefined);
assert.equal(execute("https://login.example/ad-supported?x=1"), undefined);
assert.equal(execute("https://fixture.example.other.example/ad-supported?x=1"), undefined);
console.log("Scriptlet runs only in the selected document URL.");

const initial = "https://fixture.example/";
const safeties = runtime.replace("__POYOLU_EXPECTED_URL__", JSON.stringify(initial))
  .replace("__POYOLU_INVOCATIONS__", JSON.stringify([
    { name: "set-constant", args: ["appSetting", "unimplemented-option"] },
    { name: "no-setTimeout-if", args: ["/adTimer/g"] },
  ]));
let originalTimeouts = 0;
const fixture = { URL, location: { href: initial }, appSetting: "real setting", setTimeout: () => ++originalTimeouts };
fixture.window = fixture;
vm.runInNewContext(safeties, fixture);
assert.equal(fixture.appSetting, "real setting");
assert.equal(fixture.setTimeout(function adTimer() {}, 50), 0);
assert.equal(fixture.setTimeout(function adTimer() {}, 50), 0);
assert.equal(fixture.setTimeout(function normalTimer() {}, 50), 1);
console.log("Unsupported constant leaves the page intact; regex results are repeatable.");
