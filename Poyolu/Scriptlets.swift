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
        if (parts.length > 32 || parts.some(p => !p || ['__proto__','constructor','prototype'].includes(p))) return;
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
      // A single observer per matching document. Group mutations and do no
      // work for background tabs. Pages without DOM rules get no observer.
      const jobs = [];
      const onReady = fn => jobs.push(fn);
      const observe = () => {
        if (!jobs.length) return;
        let scheduled = false;
        const pending = new Set([document]);
        const later = window.setTimeout?.bind(window);
        const flush = () => {
          scheduled = false;
          if (document.hidden || !pending.size) return;
          const roots = [...pending];
          pending.clear();
          for (const root of roots) {
            if (root !== document && !root.isConnected) continue;
            for (const fn of jobs) { try { fn(root); } catch {} }
          }
        };
        const schedule = () => {
          if (scheduled || !pending.size || document.hidden) return;
          scheduled = true;
          later(flush, 250);
        };
        const observer = new MutationObserver(records => {
          for (const record of records) {
            if (pending.has(document)) break;
            if (document.hidden || pending.size >= 32) {
              pending.clear(); pending.add(document); break;
            }
            const root = record.target;
            if (root === document || root === document.body || root === document.documentElement) {
              for (const el of record.addedNodes) {
                if (el.nodeType === 1) pending.add(el);
                if (pending.size >= 32) { pending.clear(); pending.add(document); break; }
              }
            } else pending.add(root);
          }
          schedule();
        });
        const listen = () => observer.observe(document, { childList: true, subtree: true });
        document.addEventListener('visibilitychange', () => {
          if (document.hidden) {
            observer.disconnect();
            pending.clear();
            pending.add(document);
          } else { listen(); schedule(); }
        });
        if (!document.hidden) listen();
        if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', flush, {once:true});
        else flush();
      };
      const select = (root, query) => {
        const children = root.querySelectorAll(query);
        return root !== document && root.matches(query) ? [root, ...children] : children;
      };
      const scriptlets = {
        'poyolu-text'(selector, needle, levels) {
          onReady(root => {
            const nodes = select(root, selector);
            for (let i = 0; i < Math.min(nodes.length, 400); i++) {
              let el = nodes[i];
              if (!el.textContent.includes(needle)) continue;
              for (let n = 0; n < Number(levels) && el; n++) el = el.parentElement;
              if (el && !el.matches('html,body,main') && el.style.display !== 'none')
                el.style.setProperty('display', 'none', 'important');
            }
          });
        },
        'no-requestAnimationFrame-if'(needle) {
          if (!needle) return;
          const match = toMatcher(needle), request = window.requestAnimationFrame;
          window.requestAnimationFrame = function(fn) {
            return match(String(fn)) ? 0 : request.call(this, fn);
          };
        },
        'prevent-eval-if'(needle) {
          if (!needle) return;
          const match = toMatcher(needle), original = window.eval;
          window.eval = function(input) {
            if (typeof input === 'string' && match(input)) return;
            return original(input);
          };
        },
        'adblock-defuser'() {
          function Detector() { this.listeners = []; }
          Detector.prototype = {
            setOption() { return this; },
            check() { for (const f of this.listeners) queueMicrotask(f); return true; },
            on(detected, fn) { return detected ? this : this.onNotDetected(fn); },
            onDetected() { return this; },
            onNotDetected(fn) {
              if (typeof fn === 'function') { this.listeners.push(fn); queueMicrotask(fn); }
              return this;
            },
            clearEvent() { this.listeners = []; return this; }
          };
          for (const key of ['FuckAdBlock', 'BlockAdBlock']) {
            const instance = new Detector();
            trapChain(key, () => ({ get: () => Detector, set() {} }));
            trapChain(key[0].toLowerCase() + key.slice(1), () => ({ get: () => instance, set() {} }));
          }
        },
        'poyolu-video'() {
          if (!/(^|\.)(youtube\.com|youtube-nocookie\.com)$/i.test(actual.hostname)) return;
          const clean = player => {
            if (player && typeof player === 'object' && (player.videoDetails || player.playabilityStatus)) {
              for (const key of ['playerAds', 'adPlacements', 'adSlots']) {
                if (Object.hasOwn(player, key)) { try { delete player[key]; } catch {} }
              }
            }
            return player;
          };
          let initial = clean(window.ytInitialPlayerResponse);
          trapChain('ytInitialPlayerResponse', () => ({
            get: () => initial, set(value) { initial = clean(value); }
          }));
          const json = Response.prototype.json;
          Response.prototype.json = function(...args) {
            const result = json.apply(this, args);
            return /\/youtubei\/v1\/player(?:\?|$)/.test(this.url) ? result.then(clean) : result;
          };
          const parse = JSON.parse;
          JSON.parse = function(...args) { return clean(parse.apply(this, args)); };
        },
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
            if (matches(String(fn)) && (!delay || (delay.startsWith('!') ? String(ms) !== delay.slice(1) : String(ms) === delay))) { return 0; }
            return original.call(this, fn, ms, ...rest);
          };
        },
        'no-setInterval-if'(needle, delay) {
          const matches = toMatcher(needle);
          const original = window.setInterval;
          window.setInterval = function (fn, ms, ...rest) {
            if (matches(String(fn)) && (!delay || (delay.startsWith('!') ? String(ms) !== delay.slice(1) : String(ms) === delay))) { return 0; }
            return original.call(this, fn, ms, ...rest);
          };
        },
        'remove-attr'(attributes, selector) {
          const names = (attributes || '').split('|').filter(Boolean);
          if (!names.length) { return; }
          const query = selector || names.map((n) => `[${CSS.escape(n)}]`).join(',');
          onReady(root => {
            for (const el of select(root, query)) { for (const n of names) { el.removeAttribute(n); } }
          });
        },
        'remove-class'(classes, selector) {
          const names = (classes || '').split('|').filter(Boolean);
          if (!names.length) { return; }
          const query = selector || names.map((n) => `.${CSS.escape(n)}`).join(',');
          onReady(root => {
            for (const el of select(root, query)) { el.classList.remove(...names); }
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
          if (!needle || /\s/.test(needle) || /^(method|headers|mode|body):/.test(needle)) return;
          const matches = toMatcher(needle.replace(/^url:/, ''));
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
      observe();
    })();
    """#
}
