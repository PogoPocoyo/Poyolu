/// Runs in an isolated content world, in the main frame only. Translated
/// strings are never interpolated into JavaScript or parsed as HTML.
enum PageTranslationScripts {
    static let collect = #"""
    if (!document.body) return {segments: []};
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
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    const entries = [], segments = [];
    let total = 0, visited = 0;
    while (walker.nextNode()) {
        if (++visited > 30000) return {tooLarge: true};
        const node = walker.currentNode, raw = node.nodeValue ?? '', text = raw.trim();
        if (!/\p{L}/u.test(text) || !canUse(node)) continue;
        total += text.length;
        if (text.length > 5000 || total > 80000 || segments.length >= 1200) return {tooLarge: true};
        const before = raw.indexOf(text);
        entries.push({node, raw, before, after: before + text.length});
        segments.push(text);
    }
    const restore = (state) => {
        for (const item of state.entries) {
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
    globalThis.poyoluTranslation = {token, href: location.href, entries, canUse, restore};
    return {segments};
    """#

    static let apply = #"""
    const state = globalThis.poyoluTranslation;
    if (!state || state.token !== token || state.href !== location.href ||
        replacements.length !== state.entries.length) return 0;
    let written = 0;
    for (const [i, item] of state.entries.entries()) {
        // Framework-managed or live content may have changed in the meantime.
        if (item.node.nodeValue !== item.raw || !state.canUse(item.node)) continue;
        item.rendered = item.raw.slice(0, item.before) + replacements[i] + item.raw.slice(item.after);
        item.node.nodeValue = item.rendered;
        written++;
    }
    return written;
    """#

    static let restore = #"""
    const state = globalThis.poyoluTranslation;
    if (!state || state.token !== token || state.href !== location.href) return false;
    state.restore(state);
    delete globalThis.poyoluTranslation;
    return true;
    """#
}
