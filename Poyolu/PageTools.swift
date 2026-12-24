import Foundation

/// Page scripts for the privacy and page tools: closing cookie banners,
/// per-site styles and hidden items, Hide Distracting Items, and links to
/// highlighted text.
enum PageTools {
    static let hideMessage = "poyoluHide"

    /// A JavaScript string literal for any text.
    static func literal(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode([text]),
              let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }

    /// Puts the site's own style and hidden items on the page, replacing
    /// whatever an earlier call put there. Safe to run at document start
    /// (it waits for <head>) and again at any time.
    static func siteStyle(css: String?, hidden: [String]) -> String {
        var rules = hidden.map { "\($0){display:none!important}" }.joined(separator: "\n")
        if let css, !css.isEmpty { rules += "\n" + css }
        return """
        (function() {
          var text = \(literal(rules));
          var apply = function() {
            var root = document.head || document.documentElement;
            if (!root) { return false; }
            var style = document.getElementById('poyolu-site-style');
            if (!text) { if (style) { style.remove(); } return true; }
            if (!style) { style = document.createElement('style'); style.id = 'poyolu-site-style'; }
            if (style.textContent !== text) { style.textContent = text; }
            if (style.parentNode !== root || style !== root.lastElementChild) { root.appendChild(style); }
            return true;
          };
          if (!apply()) { document.addEventListener('DOMContentLoaded', apply, { once: true }); }
          else if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', apply, { once: true }); }
        })();
        """
    }

    /// Closes cookie and consent banners, choosing "reject" or "only
    /// necessary" wherever the banner offers it, and otherwise hides the
    /// banner. Watches the page for 15 seconds after it loads, since most
    /// banners arrive late.
    static let cookieBanners = #"""
    (function() {
      if (window.__poyoluCookies) { return; }
      window.__poyoluCookies = true;
      var rejectSelectors = [
        '#onetrust-reject-all-handler', '.ot-pc-refuse-all-handler',
        '#CybotCookiebotDialogBodyButtonDecline', '#CybotCookiebotDialogBodyLevelButtonLevelOptinDeclineAll',
        '#didomi-notice-disagree-button', '.didomi-continue-without-agreeing',
        '.qc-cmp2-summary-buttons button[mode="secondary"]',
        '#truste-consent-required', '.trustarc-decline-btn',
        '.cmpboxbtnno', '#cmpwelcomebtnno',
        '.sp_choice_type_REJECT_ALL', 'button[title="Reject All"]', 'button[title="Reject all"]',
        '.osano-cm-denyAll', '.cky-btn-reject', '#cookie_action_close_header_reject',
        '.iubenda-cs-reject-btn', '[data-cookiefirst-action="reject"]', '.cc-deny',
        '#tarteaucitronAllDenied2', '.fc-cta-do-not-consent', '[data-testid="uc-deny-all-button"]',
        'button#W0wltc', 'form[action*="consent.google"] button[aria-label^="Reject"]'
      ];
      var bannerSelectors = [
        '#onetrust-banner-sdk', '#onetrust-consent-sdk', '#CybotCookiebotDialog', '#didomi-host',
        '.qc-cmp2-container', '#truste-consent-track', '#cmpbox', '#cmpbox2', '.osano-cm-window',
        '.cky-consent-container', '#cookie-law-info-bar', '#iubenda-cs-banner', '.cc-window',
        '#tarteaucitronRoot', '.fc-consent-root', '#usercentrics-root', '.cookie-banner',
        '#cookie-banner', '#cookieConsent', '#cookie-consent', '.cookie-consent', '.cookie-notice',
        '#cookie-notice', '.gdpr-banner', '#gdpr-banner', '[id^="sp_message_container"]'
      ];
      var rejectWords = /^(reject|reject all|decline|decline all|deny|deny all|refuse|refuse all|disagree|necessary only|only necessary|only essential|essential only|use necessary cookies only|allow necessary cookies only|accept necessary|accept only necessary|accept only essential|continue without accepting|reject optional cookies|reject non-essential|reject additional cookies|alle ablehnen|ablehnen|nur notwendige|tout refuser|refuser|rechazar todo|rechazar|rifiuta tutto|rifiuta|weigeren|alles weigeren)( cookies)?$/i;
      var consentWords = /cookie|consent|gdpr|privacy|tracking|datenschutz|cookies/i;
      var visible = function(el) {
        if (!el || !el.getClientRects().length) { return false; }
        var s = getComputedStyle(el);
        return s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0';
      };
      var restoreScroll = function() {
        [document.documentElement, document.body].forEach(function(el) {
          if (!el) { return; }
          var s = getComputedStyle(el);
          if (s.overflow === 'hidden' || s.overflowY === 'hidden') { el.style.setProperty('overflow', 'auto', 'important'); }
          if (s.position === 'fixed' && el === document.body) { el.style.setProperty('position', 'static', 'important'); }
        });
      };
      // A single selector traversal on the common path (no banner).
      // Later passes inspect only inserted subtrees and their consent box.
      var boxSelector = '[id*="cookie" i],[class*="cookie" i],[id*="consent" i],[class*="consent" i],[id*="gdpr" i],[class*="gdpr" i],[aria-label*="cookie" i],[aria-label*="consent" i],[role="dialog"],[aria-modal="true"]';
      var rejectSelector = rejectSelectors.join(',');
      var bannerSelector = bannerSelectors.join(',');
      var selector = [rejectSelector, boxSelector, bannerSelector].join(',');
      var pending = null, expiry = null, roots = new Set(), done = false;
      var stop = function() {
        done = true;
        document.removeEventListener('visibilitychange', visibility);
        window.__poyoluStopBanners = null;
        window.__poyoluCookies = false;
        observer.disconnect();
        clearTimeout(pending);
        clearTimeout(expiry);
        roots.clear();
      };
      var reject = function(button) {
        stop();
        button.click();
        setTimeout(restoreScroll, 300);
      };
      var check = function() {
        pending = null;
        if (done || document.hidden) { return; }
        var candidates = new Set();
        for (var root of roots) {
          if (!root.isConnected) { continue; }
          if (root !== document) {
            var owner = root.closest(boxSelector + ',' + bannerSelector);
            if (owner) { candidates.add(owner); }
            if (root.matches(selector)) { candidates.add(root); }
          }
          if (root.firstElementChild) {
            for (var node of root.querySelectorAll(selector)) { candidates.add(node); }
          }
        }
        roots.clear();
        var containers = [], banners = [];
        for (var node of candidates) {
          if (node.matches(rejectSelector) && visible(node)) { reject(node); return; }
          if (node.matches(boxSelector)) { containers.push(node); }
          if (node.matches(bannerSelector)) { banners.push(node); }
        }
        for (var c = 0; c < containers.length && c < 60; c++) {
          var box = containers[c];
          if (!visible(box)) { continue; }
          var text = (box.innerText || '').slice(0, 3000);
          if (!consentWords.test(text) && !consentWords.test(box.id + ' ' + box.className)) { continue; }
          var buttons = box.querySelectorAll('button, a[role="button"], [role="button"], input[type="button"], input[type="submit"]');
          for (var b = 0; b < buttons.length; b++) {
            var label = ((buttons[b].innerText || buttons[b].value || buttons[b].getAttribute('aria-label') || '') + '').replace(/\s+/g, ' ').trim();
            if (label.length < 40 && rejectWords.test(label) && visible(buttons[b])) {
              reject(buttons[b]); return;
            }
          }
        }
        for (var banner of banners) {
          if (visible(banner)) {
            banner.style.setProperty('display', 'none', 'important');
            restoreScroll();
          }
        }
      };
      var observer = new MutationObserver(function(records) {
        if (roots.has(document)) { return; }
        for (var record of records) {
          // A queued container will see its children when the timer fires.
          if (roots.has(record.target)) { continue; }
          for (var node of record.addedNodes) {
            var root = node.nodeType === 1 ? node : node.parentElement;
            if (!root || roots.has(root)) { continue; }
            if (roots.size >= 128) {
              // Infinite scroll often adds hundreds of siblings. Collapse
              // those entries into one subtree, preserving other dialogs.
              var parent = root.parentElement;
              if (parent) {
                for (var queued of roots) {
                  if (queued.parentElement === parent) { roots.delete(queued); }
                }
              }
              if (!parent || roots.size >= 128) {
                roots.clear(); roots.add(document); break;
              }
              roots.add(parent);
              if (parent === record.target) { break; }
              continue;
            }
            roots.add(root);
          }
          if (roots.has(document)) { break; }
        }
        if (roots.size && !pending) { pending = setTimeout(check, 250); }
      });
      var visibility = function() {
        if (done) return;
        if (document.hidden) {
          observer.disconnect(); roots.clear(); clearTimeout(pending); pending = null;
          return;
        }
        roots.add(document);
        observer.observe(document.documentElement, { childList: true, subtree: true });
        if (window.requestIdleCallback) { window.requestIdleCallback(check, { timeout: 150 }); }
        else { pending = setTimeout(check, 32); }
      };
      var start = function() {
        if (done) return;
        expiry = setTimeout(stop, 15000);
        document.addEventListener('visibilitychange', visibility);
        visibility();
      };
      window.__poyoluStopBanners = stop;
      if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', start, { once: true }); }
      else { start(); }
    })();
    """#

    /// Hide Distracting Items. start() lets a tap pick the thing under it
    /// (grown to a meaningful box) and shows a Hide button on it; Hide
    /// sends the selector to Poyolu. Once accepted, the per-site stylesheet
    /// hides it without changing the element's original inline styles.
    static let hideMode = #"""
    (function() {
      if (window.__poyoluHide) { return; }
      var box = null, button = null, chosen = null, nonce = null;
      var pending = null;
      var stable = function(name) { return /^[A-Za-z][\w-]{1,40}$/.test(name) && !/\d{3,}|[A-Z0-9]{6,}|^(css|sc|jsx|svelte|emotion)-/.test(name); };
      var unique = function(sel) { try { return document.querySelectorAll(sel).length === 1; } catch (e) { return false; } };
      var selectorFor = function(el) {
        var parts = [];
        while (el && el.nodeType === 1 && el !== document.body && el !== document.documentElement) {
          if (el.id && stable(el.id) && unique('#' + CSS.escape(el.id))) { parts.unshift('#' + CSS.escape(el.id)); break; }
          var part = el.tagName.toLowerCase();
          var classes = Array.prototype.filter.call(el.classList, stable).slice(0, 2);
          if (classes.length) { part += '.' + classes.map(function(c) { return CSS.escape(c); }).join('.'); }
          var parent = el.parentElement;
          if (parent) {
            var same = Array.prototype.filter.call(parent.children, function(s) { return s.tagName === el.tagName; });
            if (same.length > 1) { part += ':nth-of-type(' + (same.indexOf(el) + 1) + ')'; }
          }
          parts.unshift(part);
          if (unique(parts.join(' > '))) { break; }
          el = parent;
        }
        var result = parts.join(' > ');
        return parts.length && result.charAt(0) !== '#' && !unique(result) ? 'body > ' + result : result;
      };
      var pick = function(el) {
        var vw = innerWidth, vh = innerHeight;
        var small = function(r) { return r.width < 40 || r.height < 16; };
        // Grow from what was tapped to the item it belongs to: past
        // inline bits, things too small to be an item, and wrappers no
        // bigger than what they wrap.
        while (el && el.parentElement && el.parentElement !== document.body && el.parentElement !== document.documentElement) {
          var r = el.getBoundingClientRect();
          var p = el.parentElement.getBoundingClientRect();
          var inline = getComputedStyle(el).display === 'inline';
          var wrapper = Math.abs(p.width - r.width) < 8 && Math.abs(p.height - r.height) < 8;
          if (!(inline || small(r) || wrapper)) { break; }
          el = el.parentElement;
        }
        if (!el || el === document.body || el === document.documentElement) { return null; }
        var rr = el.getBoundingClientRect();
        if (rr.width >= vw * 0.98 && rr.height >= vh * 0.9) { return null; }
        return el;
      };
      var clear = function() {
        if (box) { box.remove(); box = null; }
        if (button) { button.remove(); button = null; }
        chosen = null;
      };
      var place = function() {
        if (!chosen || !box) { return; }
        var r = chosen.getBoundingClientRect();
        box.style.left = r.left + 'px'; box.style.top = r.top + 'px';
        box.style.width = r.width + 'px'; box.style.height = r.height + 'px';
        var top = Math.min(Math.max(r.top + r.height / 2 - 18, 12), innerHeight - 60);
        button.style.left = (r.left + r.width / 2) + 'px'; button.style.top = top + 'px';
      };
      var choose = function(el) {
        clear();
        chosen = el;
        box = document.createElement('div');
        box.setAttribute('style', 'position:fixed;z-index:2147483646;pointer-events:none;border-radius:10px;box-sizing:border-box;border:3px solid rgba(10,132,255,.95);background:rgba(10,132,255,.16);transition:all .22s cubic-bezier(.2,.8,.2,1);transform:scale(.96);opacity:0');
        button = document.createElement('button');
        button.textContent = 'Hide';
        button.setAttribute('style', 'all:initial;position:fixed;z-index:2147483647;transform:translateX(-50%) scale(.8);opacity:0;transition:transform .25s cubic-bezier(.2,1.4,.4,1),opacity .2s;background:rgba(10,132,255,1);color:#fff;font:600 16px -apple-system,system-ui;padding:9px 22px;border-radius:999px;box-shadow:0 6px 20px rgba(0,0,0,.3);cursor:pointer');
        document.documentElement.appendChild(box);
        document.documentElement.appendChild(button);
        place();
        requestAnimationFrame(function() {
          if (box) { box.style.transform = 'scale(1)'; box.style.opacity = '1'; }
          if (button) { button.style.transform = 'translateX(-50%) scale(1)'; button.style.opacity = '1'; }
        });
        button.addEventListener('click', function(e) {
          if (!e.isTrusted || !nonce || !chosen || pending) { return; }
          e.preventDefault(); e.stopPropagation();
          var target = chosen;
          var selector = selectorFor(target);
          if (!selector || !unique(selector) || document.querySelector(selector) !== target ||
              new TextEncoder().encode(selector).length > 4096) { clear(); return; }
          var r = target.getBoundingClientRect();
          var viewport = window.visualViewport;
          var request = { selector: selector, nonce: nonce };
          pending = request;
          clear();
          // If the browser has since navigated or declined the message,
          // don't leave this document indefinitely stuck in a pending pick.
          request.timeout = setTimeout(function() {
            if (pending === request) { pending = null; }
          }, 3000);
          webkit.messageHandlers.poyoluHide.postMessage({
            nonce: nonce, selector: selector, x: r.left - (viewport ? viewport.offsetLeft : 0),
            y: r.top - (viewport ? viewport.offsetTop : 0), w: r.width, h: r.height,
            vw: viewport ? viewport.width : innerWidth
          });
        }, true);
      };
      var onTap = function(e) {
        if (!e.isTrusted) { return; }
        if (button && (e.target === button)) { return; }
        e.preventDefault(); e.stopPropagation();
        if (pending) { return; }
        var el = pick(e.target);
        if (el && el !== chosen) { choose(el); } else { clear(); }
      };
      var block = function(e) { if (e.target !== button) { e.preventDefault(); e.stopPropagation(); } };
      window.__poyoluHide = {
        start: function(token) {
          nonce = token;
          document.addEventListener('click', onTap, true);
          // Cancel the click, not the touch sequence that creates it on iOS.
          document.addEventListener('submit', block, true);
          addEventListener('scroll', place, true);
        },
        stop: function() {
          nonce = null;
          clear();
          document.removeEventListener('click', onTap, true);
          document.removeEventListener('submit', block, true);
          removeEventListener('scroll', place, true);
        },
        commit: function(token, selector, apply) {
          var request = pending;
          if (!request || request.nonce !== token || request.selector !== selector) { return; }
          clearTimeout(request.timeout);
          pending = null;
          apply();
        },
        cancel: function() {
          if (pending) { clearTimeout(pending.timeout); }
          pending = null;
        }
      };
    })();
    """#

    static func hideStart(_ nonce: String) -> String {
        "window.__poyoluHide && window.__poyoluHide.start(\(literal(nonce)))"
    }
    static let hideStop = "window.__poyoluHide && window.__poyoluHide.stop()"
    static let hideCancel = "window.__poyoluHide && window.__poyoluHide.cancel()"

    static func hideCommit(nonce: String, selector: String, css: String?, hidden: [String]) -> String {
        """
        window.__poyoluHide && window.__poyoluHide.commit(\(literal(nonce)), \(literal(selector)), function() {
          \(siteStyle(css: css, hidden: hidden))
        });
        """
    }

    /// The text fragment (`text=…`) for the current selection, or null.
    /// Long selections use the start and end words, as Safari and Chrome do.
    static let highlightFragment = #"""
    (function() {
      var text = (window.getSelection() + '').replace(/\s+/g, ' ').trim();
      if (!text) { return null; }
      var enc = function(s) { return encodeURIComponent(s).replace(/-/g, '%2D').replace(/,/g, '%2C').replace(/&/g, '%26'); };
      var words = text.split(' ');
      if (text.length <= 80 || words.length <= 8) { return 'text=' + enc(text); }
      return 'text=' + enc(words.slice(0, 4).join(' ')) + ',' + enc(words.slice(-4).join(' '));
    })()
    """#

    /// Only the actual main document's largest/playing video, not network
    /// resource history, hidden trackers, object URLs or unrelated players.
    /// Run in the isolated tools world, only on menu open or explicit tap.
    static let nativeVideo = #"""
    (function() {
      var videos = Array.from(document.querySelectorAll('video')).slice(0, 32)
        .filter(function(v) {
          var r = v.getBoundingClientRect();
          return r.width >= 100 && r.height >= 70 && r.bottom > 0 && r.top < innerHeight &&
            !v.mediaKeys && !v.srcObject && /^https:\/\//i.test(v.currentSrc || v.src);
        });
      videos.sort(function(a, b) {
        if (a.paused !== b.paused) return a.paused ? 1 : -1;
        return b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight;
      });
      var v = videos[0];
      if (!v) return null;
      return JSON.stringify({
        url: v.currentSrc || v.src, title: document.title || '',
        position: Number.isFinite(v.currentTime) ? v.currentTime : 0,
        paused: v.paused,
        downloadable: !(v.controlsList && v.controlsList.contains('nodownload'))
      });
    })()
    """#

    /// Every video the page plays or links to, best first left to Swift:
    /// <video> and <source> addresses (with any quality label), og:video,
    /// and stream playlists or video files the page has fetched. Videos
    /// built in the page from pieces (blob: addresses) are only counted.
    static let videoSources = #"""
    (function() {
      var out = [], blob = 0;
      var add = function(u, label) {
        if (!u) { return; }
        if (u.indexOf('blob:') === 0 || u.indexOf('mediasource:') === 0) { blob++; return; }
        try { u = new URL(u, location.href).href; } catch (e) { return; }
        out.push({ u: u, l: label || '' });
      };
      document.querySelectorAll('video').forEach(function(v) {
        add(v.currentSrc || v.src, v.videoHeight ? v.videoHeight + 'p' : '');
        v.querySelectorAll('source').forEach(function(s) {
          add(s.src, ['size', 'res', 'label', 'data-res', 'data-quality', 'title'].map(function(a) { return s.getAttribute(a); }).filter(Boolean).join(' '));
        });
      });
      document.querySelectorAll('meta[property="og:video"], meta[property="og:video:url"], meta[property="og:video:secure_url"]').forEach(function(m) { add(m.content, ''); });
      performance.getEntriesByType('resource').forEach(function(e) {
        if (/\.m3u8(\?|$)|\.(mp4|m4v|webm|mov)(\?|$)/i.test(e.name)) { add(e.name, ''); }
      });
      return JSON.stringify({ items: out, blob: blob, title: document.title || '' });
    })()
    """#
}
