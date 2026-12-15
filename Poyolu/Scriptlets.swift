import Foundation

/// Poyolu's own implementations of common filter-list scriptlets. Names and
/// arguments follow the conventions filter lists use; the code is original.
enum Scriptlets {
    static let runtime = #"""
    (() => {
      'use strict';
      // A server may redirect after setup. Never apply the original
      // document's scriptlets to a different path, query, or host.
      const expected = new URL(__POYOLU_EXPECTED_URL__);
      const actual = new URL(location.href);
      expected.hash = actual.hash = '';
      if (actual.href !== expected.href) { return; }
      const invocations = __POYOLU_INVOCATIONS__;
      const toMatcher = (needle) => {
        if (!needle || needle === '*') { return () => true; }
        const negate = needle.startsWith('!');
        if (negate) { needle = needle.slice(1); }
        let test;
        const m = /^\/(.+)\/([gimsu]*)$/.exec(needle);
        if (m) { const re = new RegExp(m[1], m[2].replace('g', '')); test = (s) => re.test(s); }
        else { test = (s) => s.includes(needle); }
        return negate ? (s) => !test(String(s)) : (s) => test(String(s));
      };
      // Do not convert unknown constants to undefined: that would break a
      // legitimate page property rather than skipping an unsupported filter.
      const unsupportedConstant = Symbol();
      const constantValue = (raw) => {
        switch (raw) {
          case 'undefined': return undefined;
          case 'false': return false;
          case 'true': return true;
          case 'null': return null;
          case 'noopFunc': return function () {};
          case 'trueFunc': return function () { return true; };
          case 'falseFunc': return function () { return false; };
          case 'emptyArr': return [];
          case 'emptyObj': return {};
          case 'emptyStr': case '': return '';
          case 'yes': return 'yes';
          case 'no': return 'no';
          default:
            if (/^-?\d+(\.\d+)?$/.test(raw)) { return Number(raw); }
            return unsupportedConstant;
        }
      };
      // Defines `chain` ("a.b.c") on window, waiting for intermediate objects
      // to be created by the page if they don't exist yet.
      const trapChain = (chain, descriptorFor) => {
        const parts = chain.split('.');
        const define = (owner, index) => {
          const prop = parts[index];
          if (index === parts.length - 1) {
            try { Object.defineProperty(owner, prop, Object.assign({ configurable: true }, descriptorFor(owner, prop))); } catch (e) {}
            return;
          }
          const next = owner[prop];
          if (next && (typeof next === 'object' || typeof next === 'function')) { define(next, index + 1); return; }
          let stored = next;
          try {
            Object.defineProperty(owner, prop, {
              configurable: true,
              get() { return stored; },
              set(value) { stored = value; if (value && (typeof value === 'object' || typeof value === 'function')) { define(value, index + 1); } }
            });
          } catch (e) {}
        };
        define(window, 0);
      };
      const abortError = () => new ReferenceError('Blocked by content filtering');
      const onReady = (fn) => {
        if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', fn, { once: true }); } else { fn(); }
        new MutationObserver(fn).observe(document.documentElement, { childList: true, subtree: true });
      };
      const scriptlets = {
        'set-constant'(chain, raw) {
          const value = constantValue(raw);
          if (!chain || value === unsupportedConstant) { return; }
          trapChain(chain, () => ({ get() { return value; }, set() {} }));
        },
        'abort-on-property-read'(chain) {
          trapChain(chain, () => ({ get() { throw abortError(); }, set() {} }));
        },
        'abort-on-property-write'(chain) {
          trapChain(chain, (owner, prop) => {
            let value = owner[prop];
            return { get() { return value; }, set() { throw abortError(); } };
          });
        },
        'abort-current-script'(chain, needle) {
          const matches = toMatcher(needle);
          trapChain(chain, (owner, prop) => {
            let value = owner[prop];
            const check = () => {
              const script = document.currentScript;
              if (script && matches(script.src || script.textContent || '')) { throw abortError(); }
            };
            return { get() { check(); return value; }, set(v) { check(); value = v; } };
          });
        },
        'no-setTimeout-if'(needle, delay) {
          const matches = toMatcher(needle);
          const original = window.setTimeout;
          window.setTimeout = function (fn, ms, ...rest) {
            if (matches(String(fn)) && (!delay || String(ms) === String(delay).replace('!', ''))) { return 0; }
            return original.call(this, fn, ms, ...rest);
          };
        },
        'no-setInterval-if'(needle, delay) {
          const matches = toMatcher(needle);
          const original = window.setInterval;
          window.setInterval = function (fn, ms, ...rest) {
            if (matches(String(fn)) && (!delay || String(ms) === String(delay).replace('!', ''))) { return 0; }
            return original.call(this, fn, ms, ...rest);
          };
        },
        'remove-attr'(attributes, selector) {
          const names = (attributes || '').split('|').filter(Boolean);
          if (!names.length) { return; }
          const query = selector || names.map((n) => `[${CSS.escape(n)}]`).join(',');
          onReady(() => {
            for (const el of document.querySelectorAll(query)) { for (const n of names) { el.removeAttribute(n); } }
          });
        },
        'remove-class'(classes, selector) {
          const names = (classes || '').split('|').filter(Boolean);
          if (!names.length) { return; }
          const query = selector || names.map((n) => `.${CSS.escape(n)}`).join(',');
          onReady(() => {
            for (const el of document.querySelectorAll(query)) { el.classList.remove(...names); }
          });
        },
        'json-prune'(paths, required) {
          const remove = (paths || '').split(/\s+/).filter(Boolean);
          const need = (required || '').split(/\s+/).filter(Boolean);
          const has = (obj, path) => path.split('.').reduce((o, k) => (o && typeof o === 'object' && k in o) ? o[k] : undefined, obj) !== undefined;
          const prune = (obj) => {
            if (!obj || typeof obj !== 'object') { return obj; }
            if (need.length && !need.every((p) => has(obj, p))) { return obj; }
            for (const path of remove) {
              const keys = path.split('.');
              const last = keys.pop();
              const owner = keys.reduce((o, k) => (o && typeof o === 'object') ? o[k] : undefined, obj);
              if (owner && typeof owner === 'object') { delete owner[last]; }
            }
            return obj;
          };
          const parse = JSON.parse;
          JSON.parse = function (...args) { return prune(parse.apply(this, args)); };
          const json = Response.prototype.json;
          Response.prototype.json = function () { return json.call(this).then(prune); };
        },
        'prevent-addEventListener'(type, needle) {
          const typeMatches = toMatcher(type);
          const handlerMatches = toMatcher(needle);
          const original = EventTarget.prototype.addEventListener;
          EventTarget.prototype.addEventListener = function (t, listener, options) {
            if (typeMatches(t) && handlerMatches(String(listener))) { return; }
            return original.call(this, t, listener, options);
          };
        },
        'no-window-open-if'(needle) {
          const matches = toMatcher(needle);
          const original = window.open;
          window.open = function (url, ...rest) {
            if (matches(String(url || ''))) { return null; }
            return original.call(window, url, ...rest);
          };
        },
        'prevent-fetch'(needle) {
          const matches = toMatcher(needle);
          const original = window.fetch;
          window.fetch = function (resource, init) {
            const url = typeof resource === 'string' ? resource : (resource && resource.url) || '';
            if (matches(url)) { return Promise.resolve(new Response('', { status: 200 })); }
            return original.call(this, resource, init);
          };
        },
      };
      for (const { name, args } of invocations) {
        const fn = scriptlets[name];
        if (!fn) { continue; }
        try { fn(...args); } catch (e) {}
      }
    })();
    """#
}
