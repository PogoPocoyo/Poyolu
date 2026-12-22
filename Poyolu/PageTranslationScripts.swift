/// Runs in an isolated content world, in the main frame only. Translated
/// strings are never interpolated into JavaScript or parsed as HTML.
enum PageTranslationScripts {
    static let collect = #"""
    if (!document.body) return false;
    const excluded = 'script,style,noscript,template,svg,math,canvas,iframe,form,input,textarea,button,select,option,[contenteditable],[role="textbox"],[role="combobox"],[role="searchbox"],[hidden],[inert],[aria-hidden="true"],[translate="no"],.notranslate';
    const canUse = (node) => {
        const parent = node.parentElement;
        if (!node.isConnected || !parent || parent.closest(excluded)) return false;
        const style = window.getComputedStyle(parent);
        if (style.visibility !== 'visible') return false;
        const range = document.createRange();
        range.selectNodeContents(node);
        return Array.from(range.getClientRects()).some(rect => rect.width > 0 && rect.height > 0);
    };
    const walker = document.createNodeIterator(document.body, NodeFilter.SHOW_TEXT);
    function split(text) {
        const pieces = [];
        let start = 0;
        while (start < text.length) {
            let end = Math.min(start + 1800, text.length);
            if (end < text.length) {
                const region = text.slice(start + 900, end);
                const boundary = region.search(/\s+\S*$/u);
                if (boundary >= 0) end = start + 900 + boundary;
                else if (/^[\uDC00-\uDFFF]$/.test(text[end])) end--;
            }
            const raw = text.slice(start, end), body = raw.trim();
            if (!/\p{L}/u.test(body)) pieces.push({literal: raw});
            else {
                const offset = raw.indexOf(body);
                pieces.push({text: body, prefix: raw.slice(0, offset), suffix: raw.slice(offset + body.length)});
            }
            start = end;
        }
        return pieces;
    }
    const restore = (state) => {
        for (const item of state.applied) {
            if (item.rendered !== undefined && item.node.isConnected && item.node.nodeValue === item.rendered) {
                item.node.nodeValue = item.raw;
            }
        }
    };
    if (!globalThis.poyoluTranslationPagehide) {
        globalThis.poyoluTranslationPagehide = true;
        addEventListener('pagehide', () => {
            if (globalThis.poyoluTranslation) restore(globalThis.poyoluTranslation);
            delete globalThis.poyoluTranslation;
        });
    }
    if (globalThis.poyoluTranslation) restore(globalThis.poyoluTranslation);
    globalThis.poyoluTranslation = {token, href: location.href, walker, canUse, restore, split, applied: []};
    return true;
    """#

    static let next = #"""
    const state = globalThis.poyoluTranslation;
    if (!state || state.token !== token || state.href !== location.href || state.batch) return null;
    const entries = [], segments = [];
    let total = 0, done = false;
    // Give WebKit a chance to render between batches even on mostly excluded pages.
    for (let visited = 0; visited < 2000 && total < 12000 && segments.length < 60; visited++) {
        const node = state.walker.nextNode();
        if (!node) { done = true; break; }
        const raw = node.nodeValue ?? '', body = raw.trim();
        if (!/\p{L}/u.test(body) || !state.canUse(node)) continue;
        const pieces = state.split(raw);
        for (const piece of pieces) {
            if (piece.text !== undefined) {
                piece.index = segments.length;
                segments.push(piece.text);
                total += piece.text.length;
            }
        }
        entries.push({node, raw, pieces});
    }
    if (segments.length) state.batch = {entries, count: segments.length};
    return {segments, done};
    """#

    static let apply = #"""
    const state = globalThis.poyoluTranslation;
    if (!state || state.token !== token || state.href !== location.href ||
        !state.batch || replacements.length !== state.batch.count) return null;
    const {entries} = state.batch;
    delete state.batch;
    let written = 0;
    for (const item of entries) {
        // Framework-managed or live content may have changed in the meantime.
        if (item.node.nodeValue !== item.raw || !state.canUse(item.node)) continue;
        const rendered = item.pieces.map(piece =>
            piece.literal ?? (piece.prefix + replacements[piece.index] + piece.suffix)).join('');
        item.node.nodeValue = rendered;
        state.applied.push({node: item.node, raw: item.raw, rendered});
        written++;
    }
    return {written, skipped: entries.length - written};
    """#

    static let restore = #"""
    const state = globalThis.poyoluTranslation;
    if (!state || state.token !== token) return false;
    state.restore(state);
    delete globalThis.poyoluTranslation;
    return true;
    """#
}
