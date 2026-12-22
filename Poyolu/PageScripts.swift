import UIKit
import Foundation
import PoyoluCore

/// JavaScript that Poyolu injects into pages. All of it is Poyolu's own.
/// How dark Dark Page makes a site: true black (best on OLED screens) or
/// a soft dark grey like the system's own dark mode.
enum DarkShade: String, CaseIterable, Identifiable {
    case black, tinted

    static let key = "poyolu.darkShade"
    static var current: DarkShade {
        UserDefaults.standard.string(forKey: key).flatMap(DarkShade.init(rawValue:)) ?? .tinted
    }

    var id: String { rawValue }
    var title: String { self == .black ? "AMOLED black" : "Tinted black" }
    /// How far the page's colours are inverted: all the way turns white
    /// into #000; 0.89 turns it into #1C1C1C, a dark grey.
    var invert: Double { self == .black ? 1 : 0.89 }
    /// The page background that results, for the space around the page
    /// and the navigation bar.
    var color: UIColor { self == .black ? .black : UIColor(white: 0.11, alpha: 1) }
}

enum PageScripts {
    /// Give responsive pages a desktop-width layout viewport. The hostname
    /// guard keeps a redirect from applying the previous site's override.
    static func forceDesktopViewport(for url: URL) -> String? {
        guard AddressResolver.isStorableWebURL(url), let host = url.host,
              let data = try? JSONEncoder().encode(SiteKey.normalizedHost(host)),
              let escapedHost = String(data: data, encoding: .utf8) else { return nil }

        return #"""
        (() => {
          if (!/^(http|https):$/.test(location.protocol) ||
              location.hostname.toLowerCase().replace(/\.$/, '') !== \#(escapedHost)) return;
          const content = 'width=1280';
          const isViewport = element => element.localName === 'meta' &&
            (element.getAttribute('name') || '').toLowerCase() === 'viewport';
          let observer;
          let corrections = 0;
          function enforce(head) {
            const viewports = Array.from(head.querySelectorAll('meta[name]')).filter(isViewport);
            const mismatched = viewports.filter(tag => tag.getAttribute('content') !== content);
            if (viewports.length && !mismatched.length) return;
            // Don't fight an app that constantly replaces its viewport.
            if (corrections++ >= 24) { observer.disconnect(); return; }
            if (!viewports.length) {
              const tag = document.createElement('meta');
              tag.setAttribute('name', 'viewport');
              tag.setAttribute('content', content);
              head.prepend(tag);
            } else {
              mismatched.forEach(tag => tag.setAttribute('content', content));
            }
          }
          function attach() {
            if (!document.head) return;
            bootstrap.disconnect();
            const head = document.head;
            observer = new MutationObserver(records => {
              if (records.some(record => record.type === 'childList' || record.target.localName === 'meta')) {
                enforce(head);
              }
            });
            observer.observe(head, { childList: true, subtree: true, attributes: true,
                                     attributeFilter: ['content', 'name'] });
            enforce(head);
          }
          const bootstrap = new MutationObserver(attach);
          bootstrap.observe(document, { childList: true, subtree: true });
          attach();
          document.addEventListener('DOMContentLoaded', () => bootstrap.disconnect(), { once: true });
        })();
        """#
    }

    static let resourceMessage = "poyoluResources"
    static let passkeyMessage = "poyoluPasskey"

    /// In builds without passkey support, tells Poyolu when a page's passkey
    /// request fails so it can offer Safari. It never sees or changes the
    /// request or its result.
    static let passkeyWatcher = #"""
    (function() {
      var credentials = navigator.credentials;
      if (!credentials || !credentials.get) { return; }
      function watch(name) {
        var original = credentials[name];
        if (typeof original !== 'function') { return; }
        credentials[name] = function(options) {
          var promise = original.apply(credentials, arguments);
          if (options && options.publicKey) {
            promise.catch(function(error) {
              if (error && (error.name === 'NotAllowedError' || error.name === 'SecurityError' || error.name === 'NotSupportedError')) {
                try { window.webkit.messageHandlers.poyoluPasskey.postMessage(error.name); } catch (e) {}
              }
            });
          }
          return promise;
        };
      }
      watch('get');
      watch('create');
    })();
    """#

    /// Interaction tracking also runs when blocking is disabled. Redirect
    /// policy must never depend on whether resource counting is enabled.
    static let interactions = #"""
    (() => {
      if (window.__poyoluInteractions) { return; }
      window.__poyoluInteractions = true;
      window.__poyoluLastInteraction = 0;
      const mark = () => { window.__poyoluLastInteraction = Date.now(); };
      for (const type of ['pointerdown', 'touchstart', 'keydown', 'click']) {
        window.addEventListener(type, mark, { capture: true, passive: true });
      }
    })();
    """#

    /// WebKit enforces blocking separately. Delaying the estimate gives page
    /// scripts and layout priority without delaying the interaction listeners.
    static let pageObserver = interactions + #"""
    (() => {
      if (window.__poyoluObserver) { return; }
      window.__poyoluObserver = true;
      const handler = window.webkit?.messageHandlers?.poyoluResources;
      if (!handler) { return; }
      const LIMIT = 1200;
      const WINDOW_MS = 12000;
      const seen = new Set(), queue = new Set();
      const selector = 'img[src],script[src],iframe[src],frame[src],link[href],video[src],audio[src],source[src]';
      const types = { IMG: 'image', SCRIPT: 'script', IFRAME: 'document', FRAME: 'document',
                      VIDEO: 'media', AUDIO: 'media', SOURCE: 'media' };
      const initiators = { img: 'image', script: 'script', link: 'style-sheet', css: 'style-sheet',
                           iframe: 'document', beacon: 'ping', video: 'media', audio: 'media' };
      let pending = [], timer = null, scanTimer = null;
      const flush = () => {
        timer = null;
        if (pending.length) { handler.postMessage(pending); pending = []; }
      };
      const report = (url, type) => {
        if (stopped || seen.size >= LIMIT || !url || seen.has(url) || !/^https?:/i.test(url)) { return; }
        seen.add(url);
        pending.push({ u: url, t: type });
        if (!timer) { timer = setTimeout(flush, 400); }
        if (seen.size === LIMIT) { finish(true); }
      };
      const resource = el => {
        const type = el.tagName === 'LINK' && (el.rel || '').toLowerCase().includes('stylesheet')
          ? 'style-sheet' : (types[el.tagName] || 'raw');
        report(el.src || el.href, type);
      };
      const scan = root => {
        if (root.matches?.(selector)) { resource(root); }
        if (seen.size >= LIMIT || !root.firstElementChild) { return; }
        for (const el of root.querySelectorAll(selector)) {
          resource(el);
          if (stopped || seen.size >= LIMIT) { break; }
        }
      };
      const drain = () => {
        scanTimer = null;
        let left = 300;
        for (const node of queue) {
          queue.delete(node);
          scan(node);
          if (stopped || --left === 0 || seen.size >= LIMIT) { break; }
        }
        if (queue.size) { scanTimer = setTimeout(drain, 250); }
      };
      const observer = new MutationObserver(mutations => {
        for (const m of mutations) {
          if (stopped || seen.size >= LIMIT) { return; }
          if (m.type === 'attributes') { resource(m.target); continue; }
          for (const node of m.addedNodes) {
            if (node.nodeType !== 1) { continue; }
            // Non-resource leaves are common in feeds. Children appended
            // later produce their own mutations.
            if (!node.firstElementChild && !types[node.tagName] && node.tagName !== 'LINK') { continue; }
            if (queue.size >= LIMIT) { queue.delete(queue.values().next().value); }
            queue.add(node);
          }
        }
        if (queue.size && !scanTimer) { scanTimer = setTimeout(drain, 250); }
      });
      let deadline = null, initialDone = false, stopped = false;
      const finish = deliver => {
        stopped = true;
        observer.disconnect();
        queue.clear();
        clearTimeout(scanTimer);
        clearTimeout(timer);
        clearTimeout(deadline);
        if (deliver) flush();
        pending = [];
        seen.clear();
        document.removeEventListener('visibilitychange', visibility);
        window.removeEventListener('pagehide', leave);
        window.__poyoluStopEstimate = null;
        window.__poyoluObserver = false;
      };
      const leave = () => finish(false);
      const visibility = () => {
        if (document.hidden) {
          observer.disconnect();
          queue.clear();
          clearTimeout(scanTimer);
          scanTimer = null;
          return;
        }
        if (stopped) return;
        observer.observe(document.documentElement, { childList: true, subtree: true,
                         attributes: true, attributeFilter: ['src', 'href'] });
        if (!initialDone) {
          if (window.requestIdleCallback) window.requestIdleCallback(initial, { timeout: 250 });
          else setTimeout(initial, 32);
        }
      };
      const initial = () => {
        if (initialDone || stopped || document.hidden || seen.size >= LIMIT) return;
        initialDone = true;
        scan(document);
        if (stopped || seen.size >= LIMIT) { return; }
        for (const entry of performance.getEntriesByType('resource')) {
          report(entry.name, initiators[entry.initiatorType] || 'raw');
          if (stopped || seen.size >= LIMIT) { break; }
        }
      };
      window.__poyoluStopEstimate = leave;
      document.addEventListener('visibilitychange', visibility);
      window.addEventListener('pagehide', leave, {once:true});
      deadline = setTimeout(() => finish(true), WINDOW_MS);
      visibility();
    })();
    """#

    private static let lowPowerEstimate = pageObserver
        .replacingOccurrences(of: "const LIMIT = 1200;", with: "const LIMIT = 300;")
        .replacingOccurrences(of: "const WINDOW_MS = 12000;", with: "const WINDOW_MS = 4000;")

    static func resourceEstimate(lowPower: Bool) -> String {
        lowPower ? lowPowerEstimate : pageObserver
    }

    /// Picture in Picture for the page's video: the one playing, else the
    /// largest one on screen. "enter" (auto, on leaving the app) only
    /// takes a playing video; "toggle" (the menu) also leaves PiP.
    /// "available" checks eligibility without changing playback.
    static func pictureInPicture(_ action: String) -> String {
        """
        (() => {
          const action = '\(action)';
          const videos = Array.from(document.querySelectorAll('video'));
          for (const frame of document.querySelectorAll('iframe')) {
            try { videos.push(...frame.contentDocument.querySelectorAll('video')); } catch (e) {}
          }
          const inPiP = videos.find(v => v.webkitPresentationMode === 'picture-in-picture');
          if (inPiP) {
            if (action === 'toggle' || action === 'exit') { inPiP.webkitSetPresentationMode('inline'); return 'inline'; }
            return 'pip';
          }
          if (action === 'exit') return 'none';
          const area = v => { const r = v.getBoundingClientRect(); return Math.max(0, r.width) * Math.max(0, r.height); };
          const usable = videos.filter(v => v.readyState >= 2 && !v.disablePictureInPicture
            && v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture'));
          if (action === 'available') return usable.length ? 'available' : 'none';
          const playing = usable.filter(v => !v.paused && !v.ended).sort((a, b) => area(b) - area(a));
          let video = playing[0];
          if (!video && action === 'toggle') video = usable.sort((a, b) => area(b) - area(a))[0];
          if (!video) return 'none';
          video.webkitSetPresentationMode('picture-in-picture');
          if (video.paused && action === 'toggle') video.play().catch(() => {});
          return 'pip';
        })();
        """
    }

    static let secondsSinceInteraction = #"""
    (() => { const t = window.__poyoluLastInteraction || 0; return t ? (Date.now() - t) / 1000 : -1; })()
    """#

    /// Injected in a private content world. A site's own dark theme wins even
    /// when the user explicitly requests dark rendering on this site.
    static func setDarkMode(_ enabled: Bool, shade: DarkShade = .current) -> String {
        guard enabled else { return "globalThis.__poyoluAppearance?.stop(); 0" }
        return shade == .black ? blackSource : tintedSource
    }

    // Each of the two immutable scripts is prepared at most once per process.
    private static let blackSource = makeDarkSource(.black)
    private static let tintedSource = makeDarkSource(.tinted)
    private static func makeDarkSource(_ shade: DarkShade) -> String {
        darkPageSource
            .replacingOccurrences(of: "__SHADE__", with: shade == .black ? "#000" : "#1c1c1c")
            .replacingOccurrences(of: "__INVERT__", with: String(shade.invert))
    }

    static let nativeCanvasMessage = "poyoluNativeCanvas"

    static let darkPageSource = #"""
    (() => {
      const key = '__poyoluAppearance', mode = '__SHADE__';
      const previous = globalThis[key];
      if (previous?.mode === mode) { previous.refresh(); return 1; }
      previous?.stop();
      const style = document.createElement('style');
      style.id = 'poyolu-dark-mode';
      // The guard is replaced synchronously once a background can be read.
      // Never turn a live filter off across an animation frame.
      const guard = 'html{background:__SHADE__!important}body{opacity:0!important;transition:none!important}';
      const filter = 'html{filter:invert(__INVERT__) hue-rotate(180deg)!important}' +
        ':is(img,video,canvas,svg image,iframe,embed,object,[style*="background-image"])' +
        '{filter:invert(1) hue-rotate(180deg)!important}';
      const white = 'html{background-color:#fff!important}';
      let stopped = false, pending = true, root, body, timer, frame, fallback = false;
      let applied = '', lastCheck = -Infinity, burst = 0;
      // Only the host binds a committed document revision. Keep the latest
      // resolved native colour in memory; send changes, never scroll events.
      let canvasToken = null, nativeCanvas = null, lastCanvas = undefined;
      function reportCanvas() {
        if (canvasToken == null) return;
        const signature = JSON.stringify(nativeCanvas);
        if (signature === lastCanvas) return;
        try {
          const handler = globalThis.webkit?.messageHandlers?.poyoluNativeCanvas;
          if (!handler) return;
          handler.postMessage({ token: canvasToken, rgb: nativeCanvas });
          lastCanvas = signature;
        } catch (_) {}
      }
      function bindCanvas(token) {
        canvasToken = token;
        lastCanvas = undefined;
        reportCanvas();
      }
      const events = new AbortController();
      const options = { signal: events.signal };
      const theme = matchMedia('(prefers-color-scheme: dark)');
      const write = css => {
        if (css !== applied) { style.textContent = css; applied = css; }
      };
      const color = el => {
        if (!el) return null;
        const value = getComputedStyle(el).backgroundColor;
        if (!value.startsWith('rgb')) return null;
        const c = value.match(/[\d.]+/g)?.map(Number);
        if (!c || c.length < 3 || (c.length > 3 && c[3] < 0.1)) return null;
        return c;
      };
      const luminance = c => c == null ? null : 0.2126*c[0] + 0.7152*c[1] + 0.0722*c[2];
      const opaqueDark = c => c != null && (c.length === 3 || c[3] === 1) &&
        c.slice(0,3).every(v => Number.isFinite(v) && v >= 0 && v <= 255) &&
        luminance(c) < 115 ? c.slice(0,3) : null;
      const attrs = { attributes:true, attributeFilter:
        ['class','style','data-theme','data-mode','data-color-scheme','data-dark-mode','color-scheme'] };
      function resolve() {
        if (stopped || !document.documentElement) return;
        // History restoration can replace the provisional root while leaving
        // the document and isolated world's controller alive.
        if (root !== document.documentElement) {
          root = document.documentElement;
          body = undefined;
        }
        clearTimeout(timer);
        if (frame) { cancelAnimationFrame(frame); frame = 0; }
        try {
          if (!style.isConnected) (document.head || root).appendChild(style);
          if (body !== document.body) {
            body = document.body;
            changes.disconnect();
            changes.observe(root, attrs);
            if (body) changes.observe(body, attrs);
          }
          // Read original colours. The filter does not affect computed colours.
          // The white fallback is only needed on a transparent canvas.
          if (pending || fallback) write('');
          pending = false;
          const canvas = color(root);
          const bodyColor = color(body);
          const lum = luminance(bodyColor) ?? luminance(canvas);
          const scheme = getComputedStyle(root).colorScheme;
          const native = lum != null ? lum < 115 :
            (scheme.split(/\s+/).includes('dark') && (theme.matches || !scheme.includes('light')));
          fallback = !native && canvas == null;
          write(native ? '' : filter + (fallback ? white : ''));
          // Preserve the already-dark document's own opaque canvas.
          // A filtered/light or transparent document retains the chosen shade.
          nativeCanvas = native ? (opaqueDark(bodyColor) ?? opaqueDark(canvas)) : null;
          reportCanvas();
        } catch (_) { stop(); }
      }
      function schedule() {
        if (frame || stopped) return;
        frame = requestAnimationFrame(() => { frame = 0; resolve(); });
      }
      const changes = new MutationObserver(records => {
        // Some sites animate inline style attributes every frame. Bound this
        // burst and coalesce until they settle instead of tracking the animation.
        const now = performance.now();
        burst = now - lastCheck < 100 ? burst + 1 : 0;
        lastCheck = now;
        // A theme class can change in a site's own animation-frame callback.
        // Resolve the first change in this microtask before WebKit paints.
        if (burst === 0 || records.some(r => r.attributeName.startsWith('data-'))) resolve();
        else if (burst < 4) schedule();
        else {
          clearTimeout(timer);
          timer = setTimeout(schedule, 120);
        }
      });
      const bootstrap = new MutationObserver(attach);
      function attach() {
        if (!document.documentElement) return;
        if (root !== document.documentElement) {
          root = document.documentElement;
          bootstrap.disconnect();
          (document.head || root).appendChild(style);
          if (!document.body && document.readyState === 'loading') {
            write(guard);
            bootstrap.observe(root, {childList:true});
            timer = setTimeout(resolve, 160);
          }
        }
        if (document.body || document.readyState !== 'loading') {
          bootstrap.disconnect();
          if (pending && applied === guard) schedule();
          else resolve();
        }
      }
      function stop() {
        stopped = true;
        clearTimeout(timer);
        if (frame) cancelAnimationFrame(frame);
        bootstrap.disconnect(); changes.disconnect(); events.abort();
        style.remove(); delete globalThis[key];
      }
      globalThis[key] = { mode, stop, refresh:resolve, bindCanvas };
      document.addEventListener('DOMContentLoaded', () => { bootstrap.disconnect(); resolve(); },
                                { ...options, once:true });
      window.addEventListener('load', schedule, { ...options, once:true });
      window.addEventListener('pageshow', e => {
        if (e.persisted || !style.isConnected || root !== document.documentElement) resolve();
      }, options);
      theme.addEventListener('change', schedule, options);
      document.addEventListener('load', e => {
        if (e.target?.localName === 'link' && e.target.rel === 'stylesheet') schedule();
      }, { ...options, capture:true });
      document.addEventListener('transitionend', e => {
        if ((e.target === root || e.target === body) && e.propertyName === 'background-color') schedule();
      }, options);
      bootstrap.observe(document, {childList:true});
      attach();
      return 1;
    })()
    """#

    /// Finds the main article and returns a sanitised copy as JSON.
    static let readerExtraction = #"""
    (() => { try {
      const cleanText = (el) => (el.innerText || el.textContent || '').trim();
      const textLength = (el) => cleanText(el).length;
      // Readability-style: every paragraph gives its length to its parent
      // and grandparent and half of it to the element above, so the box that holds most
      // of the article's paragraphs wins, however deeply they are nested.
      const noise = 'nav, footer, aside, header, form, [role="navigation"], [role="complementary"], [aria-hidden="true"]';
      const scores = new Map();
      for (const p of document.querySelectorAll('p, pre, blockquote, li')) {
        if (p.closest(noise + ', [hidden]') || !p.getClientRects().length || getComputedStyle(p).visibility === 'hidden') { continue; }
        const n = textLength(p);
        if (n < (p.tagName === 'LI' ? 80 : 25)) { continue; }
        let el = p.parentElement, weight = 1;
        for (let i = 0; el && el !== document.body && el !== document.documentElement && i < 3; i++) {
          scores.set(el, (scores.get(el) || 0) + n * weight);
          el = el.parentElement;
          if (i === 1) { weight = 0.5; }
        }
      }
      let best = null, bestScore = 0;
      for (const [el, raw] of scores) {
        let score = raw;
        if (el.tagName === 'ARTICLE' || el.getAttribute('itemprop') === 'articleBody') { score *= 1.3; }
        const name = ((el.getAttribute('class') || '') + ' ' + (el.id || '')).toLowerCase();
        if (/comment|sidebar|footer|promo|related|share|nav|menu|ad-|cookie|newsletter/.test(name)) { score *= 0.3; }
        if (/article|content|post|story|entry|body|text/.test(name)) { score *= 1.15; }
        if (score > bestScore) { best = el; bestScore = score; }
      }
      // Semantic articles can be short or use plain divs instead of paragraphs.
      // Favor explicit article bodies and reject navigation-heavy landmarks.
      const semanticCandidates = ['[itemprop="articleBody"]', 'article', '[role="main"], main']
        .flatMap(selector => [...document.querySelectorAll(selector)])
        .filter(el => {
          if (el.closest(noise + ', [hidden]') || !el.getClientRects().length) { return false; }
          const size = textLength(el);
          const links = [...el.querySelectorAll('a')].reduce((n, link) => n + textLength(link), 0);
          return size - links >= 80 && links < size * 0.55;
        });
      const semantic = semanticCandidates.find(el => best && el.contains(best)) || semanticCandidates[0];
      if (semantic && (!best || !semantic.contains(best) || bestScore < 250)) { best = semantic; }
      if (!best || (!semantic && bestScore < 250)) {
        return JSON.stringify({ title: document.title || '', html: '', text: '' });
      }
      const allowed = new Set(['P','H1','H2','H3','H4','H5','H6','UL','OL','LI','BLOCKQUOTE','PRE','CODE','EM','STRONG','B','I','A','IMG','FIGURE','FIGCAPTION','BR','HR','TABLE','THEAD','TBODY','TR','TD','TH','SUP','SUB']);
      const skip = new Set(['SCRIPT','STYLE','NOSCRIPT','IFRAME','FORM','BUTTON','INPUT','SELECT','TEXTAREA','NAV','ASIDE','FOOTER','SVG']);
      const copy = (node, out) => {
        for (const child of node.childNodes) {
          if (child.nodeType === 3) { out.appendChild(document.createTextNode(child.textContent)); continue; }
          if (child.nodeType !== 1 || skip.has(child.tagName) || child.hidden || child.getAttribute('aria-hidden') === 'true') { continue; }
          const style = window.getComputedStyle(child);
          if (style.display === 'none' || style.visibility === 'hidden') { continue; }
          if (allowed.has(child.tagName)) {
            const el = document.createElement(child.tagName);
            if (child.tagName === 'A' && child.href && /^https?:/.test(child.href)) { el.setAttribute('href', child.href); }
            if (child.tagName === 'IMG') {
              const src = child.currentSrc || child.src;
              if (!src || !/^https?:/.test(src)) { continue; }
              el.setAttribute('src', src);
              if (child.alt) { el.setAttribute('alt', child.alt); }
            }
            copy(child, el);
            out.appendChild(el);
          } else {
            copy(child, out);
          }
        }
      };
      const container = document.createElement('div');
      copy(best, container);
      const meta = (name) => { const m = document.querySelector(`meta[property="${name}"], meta[name="${name}"]`); return m ? m.content : null; };
      const heading = document.querySelector('h1');
      return JSON.stringify({
        title: meta('og:title') || (heading && cleanText(heading)) || document.title,
        byline: meta('author'),
        siteName: meta('og:site_name'),
        html: container.innerHTML,
        text: container.innerText || container.textContent || ''
      });
    } catch (e) { return JSON.stringify({ title: document.title || '', html: '', text: '' }); } })()
    """#

    /// Builds the scriptlet bundle for a page from the invocations that apply to it.
    static func scriptletBundle(_ invocations: [ScriptletLibrary.Invocation], pageURL: URL) -> String? {
        guard !invocations.isEmpty,
              let data = try? JSONEncoder().encode(invocations),
              let json = String(data: data, encoding: .utf8),
              let urlData = try? JSONEncoder().encode(pageURL.absoluteString),
              let urlJSON = String(data: urlData, encoding: .utf8) else { return nil }
        // Substitute each placeholder once. A URL can contain literal template text.
        let template = Scriptlets.runtime
        guard let address = template.range(of: "__POYOLU_EXPECTED_URL__"),
              let actions = template.range(of: "__POYOLU_INVOCATIONS__") else { return nil }
        return String(template[..<address.lowerBound]) + urlJSON
            + String(template[address.upperBound..<actions.lowerBound]) + json
            + String(template[actions.upperBound...])
    }
}
