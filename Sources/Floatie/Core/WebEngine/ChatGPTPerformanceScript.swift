import Foundation

/// Keeps long ChatGPT conversations responsive in WebKit.
///
/// Profiling showed nearly every keystroke (and each inserted icon) forcing WebKit to recompute styles for the
/// whole page, so the cost grows with the length of the conversation. The script:
///  1. Collapses messages far outside the viewport: their children get `display: none`, which takes them out of
///     style resolution, while the message keeps its measured height so scrolling doesn't move.
///     (`content-visibility` was measured too: WebKit still resolves the styles, so it doesn't help.)
///     In a long, partly visible message the blocks inside it (paragraphs, code blocks, ...) are collapsed, so a
///     conversation with a few huge answers benefits too. This also makes scrolling cheaper: WebKit recomputes
///     the overlap of every layered element (code blocks, sticky headers, math) on each scroll step.
///  2. Hides the `load` events of SVG `<use>` icons from the page, whose listener forces a restyle per icon.
///
/// The conversation is found by its layout (the scrolling area holding most of the page's elements), not by
/// ChatGPT's class names or test IDs, which change. If nothing fits, the page behaves as without the script.
/// Every change is checked before it is painted: if the page height or the text in view moved, it is undone. If
/// pieces keep getting hidden and shown again, the script turns itself off for that conversation.
/// Runs in Floatie's internal content world and does nothing on other hosts.
enum ChatGPTPerformanceScript {
    static let messageName = "floatiePerf"

    static let source = #"""
    (function () {
      if (location.hostname !== 'chatgpt.com' || window.__floatiePerf) return;
      window.__floatiePerf = true;

      document.addEventListener('load', function (e) {
        if (e.target instanceof SVGUseElement) e.stopImmediatePropagation();
      }, true);

      const OFF = 'data-floatie-off';
      const MARGIN = 1200;      // px kept rendered above and below the viewport
      const TALL = 1200;        // anything taller than this is also collapsed piece by piece
      const KEEP_LAST = 6;      // the last pieces always stay (a reply may be streaming)
      const MIN_ELEMENTS = 3000; // smaller conversations are left alone
      let units = new Set(), kidsOf = new Map(), keep = new Set(), scroller = null, width = 0;
      let io = null, resize = null, pending = false, scanMs = 0, widthTimer = 0;
      let never = new WeakSet(), hides = new WeakMap(), checksLeft = 60, offPath = null, notes = 0, reportTimer = 0, reportedPath = null;

      const report = (text) => { try { window.webkit.messageHandlers.floatiePerf.postMessage(text); } catch (_) {} };
      const show = (el) => { el.removeAttribute(OFF); ['h', 'mt', 'mb'].forEach((k) => el.style.removeProperty('--floatie-' + k)); };
      const inUse = (el) => {
        if (el.contains(document.activeElement)) return true;
        const s = getSelection();
        return !!s && !s.isCollapsed && s.intersectsNode(el);
      };
      const count = (el) => el.getElementsByTagName('*').length;
      // ChatGPT keeps conversations you left in the page with display: none, so those are skipped.
      const biggestKid = (el) => {
        let next = null, most = -1;
        for (const k of el.children) { const n = count(k); if (n > most && getComputedStyle(k).display !== 'none') { most = n; next = k; } }
        return next;
      };
      // From the body, follow the child holding the most elements until one scrolls a long way.
      const findScroller = () => {
        for (let el = document.body; el && count(el) >= MIN_ELEMENTS;) {
          if (el !== document.body && el.scrollHeight > el.clientHeight * 3 && /auto|scroll/.test(getComputedStyle(el).overflowY)) return el;
          el = biggestKid(el);
        }
        return null;
      };
      const flowKids = (el) => {
        const out = [];
        for (const k of el.children) {
          if (k.getBoundingClientRect().height > 0) out.push(k);
          else if (k.childElementCount && getComputedStyle(k).display === 'contents') out.push(...flowKids(k));
        }
        return out;
      };
      // Everything that may be collapsed: each piece of the conversation and, for tall ones, the pieces inside.
      const collect = (el, depth, found, tree) => {
        found.add(el);
        let kids = [];
        if (el.hasAttribute(OFF)) kids = (kidsOf.get(el) || []).filter((k) => k.isConnected);   // can't be measured now
        else if (depth < 25 && !el.matches('pre, table') && el.getBoundingClientRect().height > TALL) kids = flowKids(el);
        if (kids.length) { tree.set(el, kids); kids.forEach((k) => collect(k, depth + 1, found, tree)); }
      };
      const collectAll = () => {
        const found = new Set(), tree = new Map();
        if (scroller) flowKids(scroller).forEach((k) => collect(k, 0, found, tree));
        const kept = new Set();
        Array.from(found).filter((u) => !tree.has(u)).slice(-KEEP_LAST).forEach((u) => {
          for (let e = u; e && e !== scroller; e = e.parentElement) kept.add(e);
        });
        kidsOf = tree;
        return [found, kept];
      };

      // The margin an element really has on one side: a first/last child's margin sticks out through its parent
      // (CSS margin collapsing), and would be lost with the child hidden.
      const marginOf = (el, top) => {
        const M = top ? 'marginTop' : 'marginBottom', P = top ? 'paddingTop' : 'paddingBottom', B = top ? 'borderTopWidth' : 'borderBottomWidth';
        const isBlock = (c) => (c.display === 'block' || c.display === 'list-item') && c.float === 'none' && c.position !== 'absolute' && c.position !== 'fixed';
        let c = getComputedStyle(el), max = Math.max(0, parseFloat(c[M]) || 0), min = Math.min(0, parseFloat(c[M]) || 0);
        const pd = getComputedStyle(el.parentElement).display;
        if (pd.includes('flex') || pd.includes('grid')) return max + min;
        for (let e = el; isBlock(c) && c.overflowY === 'visible' && !parseFloat(c[P]) && !parseFloat(c[B]);) {
          let n = top ? e.firstChild : e.lastChild, nc = null;
          for (; n; n = top ? n.nextSibling : n.previousSibling) {
            if (n.nodeType === 3 && n.data.trim()) return max + min;
            if (n.nodeType !== 1) continue;
            nc = getComputedStyle(n);
            if (nc.display !== 'none' && nc.position !== 'absolute' && nc.position !== 'fixed') break;
          }
          if (!n || !isBlock(nc)) break;
          e = n; c = nc;
          const m = parseFloat(c[M]) || 0; max = Math.max(max, m); min = Math.min(min, m);
        }
        return max + min;
      };

      const describe = (el) => {
        const c = getComputedStyle(el), p = getComputedStyle(el.parentElement);
        return el.localName + ' ' + [c.display, c.position, c.overflowY, c.contentVisibility, c.height, 'max ' + c.maxHeight].join(',') +
               ' in ' + el.parentElement.localName + ' ' + [p.display, p.flexDirection, p.position].join(',');
      };
      const turnOff = (why) => {
        offPath = location.pathname;
        scroller = null; rebuild();
        report('turned off for this conversation: ' + why);
      };
      const apply = (list) => {
        for (const [el, h, mt, mb] of list) {
          el.style.setProperty('--floatie-h', h + 'px');
          el.style.setProperty('--floatie-mt', mt + 'px');
          el.style.setProperty('--floatie-mb', mb + 'px');
          el.setAttribute(OFF, '');
        }
      };
      // Hides the pieces, then checks that nothing moved; otherwise undoes it and narrows down which piece did.
      const hideChecked = (list, anchor) => {
        if (!list.length) return true;
        if (checksLeft <= 0) return false;
        const H = scroller.scrollHeight, T = scroller.scrollTop, a = anchor && anchor.getBoundingClientRect();
        apply(list);
        const b = anchor && anchor.getBoundingClientRect();
        if (Math.abs(scroller.scrollHeight - H) <= 1 && Math.abs(scroller.scrollTop - T) <= 1 &&
            (!a || (Math.abs(a.top - b.top) <= 1 && Math.abs(a.height - b.height) <= 1))) return true;
        checksLeft--;
        const lost = H - scroller.scrollHeight;
        list.forEach(([el]) => show(el));
        scroller.scrollTop = T;
        if (list.length === 1) {
          never.add(list[0][0]);
          if (notes++ < 4) report('left alone, height changed by ' + Math.round(lost) + ': ' + describe(list[0][0]));
          return true;
        }
        const mid = list.length >> 1;
        return hideChecked(list.slice(0, mid), anchor) && hideChecked(list.slice(mid), anchor);
      };

      const onIntersect = (entries) => {
        if (!scroller) return;
        const hide = [], view = scroller.getBoundingClientRect(), now = performance.now();
        for (const e of entries) {
          const el = e.target;
          if (e.isIntersecting || keep.has(el)) { if (el.hasAttribute(OFF)) show(el); continue; }
          if (!el.childElementCount || el.hasAttribute(OFF) || never.has(el) || inUse(el)) continue;
          const r = el.getBoundingClientRect();
          // Checked here too: the observer calls an element "not intersecting" if its layout bypasses the scroller.
          if (r.height < 1 || (r.bottom > view.top - 200 && r.top < view.bottom + 200)) continue;
          const past = (hides.get(el) || []).filter((t) => now - t < 3000);
          past.push(now); hides.set(el, past);
          if (past.length > 4) { turnOff('pieces kept getting hidden and shown'); return; }
          hide.push([el, r.height, marginOf(el, true), marginOf(el, false)]);
        }
        if (!hide.length) return;
        const hit = document.elementFromPoint(view.left + view.width / 2, view.top + view.height / 2);
        const anchor = hit && scroller.contains(hit) && hit !== scroller ? hit : null;
        if (!hideChecked(hide, anchor)) turnOff('too many pieces changed height');
      };

      const rebuild = () => {
        if (io) io.disconnect();
        if (resize) resize.disconnect();
        io = resize = null;
        document.querySelectorAll('[' + OFF + ']').forEach(show);
        units = new Set(); kidsOf = new Map(); keep = new Set();
        if (!scroller) return;
        width = scroller.clientWidth;
        [units, keep] = collectAll();
        io = new IntersectionObserver(onIntersect, { root: scroller, rootMargin: MARGIN + 'px 0px' });
        units.forEach((u) => io.observe(u));
        // Saved heights are only valid for the width they were measured at.
        resize = new ResizeObserver(() => {
          if (!scroller) return;
          if (!scroller.clientHeight) queue();   // hidden by the page: look for the conversation now shown
          else if (scroller.clientWidth !== width) {
            clearTimeout(widthTimer);
            widthTimer = setTimeout(() => { if (scroller && scroller.clientWidth !== width) rebuild(); }, 150);
          }
        });
        resize.observe(scroller);
      };

      const update = () => {
        if (offPath === location.pathname) return;
        if (offPath !== null) { offPath = null; checksLeft = 60; }
        if (!scroller || !scroller.clientHeight || count(scroller) < MIN_ELEMENTS) {
          const s = findScroller();
          if (s !== scroller || (s && !io)) { scroller = s; rebuild(); }
          return;
        }
        const [found, kept] = collectAll();
        units.forEach((u) => { if (!found.has(u)) { io.unobserve(u); show(u); } });
        found.forEach((u) => { if (!units.has(u)) io.observe(u); });
        // Pieces that just stopped being the last ones get evaluated again.
        keep.forEach((u) => { if (!kept.has(u) && found.has(u)) { io.unobserve(u); io.observe(u); } });
        units = found; keep = kept;
        // A copy the page made of a hidden piece carries the attribute but isn't watched: show it.
        document.querySelectorAll('[' + OFF + ']').forEach((el) => { if (!units.has(el)) show(el); });
      };
      const scan = () => {
        const t = performance.now();
        update();
        scanMs = performance.now() - t;
        pending = false;
        scheduleReport();
      };

      const queue = () => { if (!pending) { pending = true; setTimeout(scan, Math.max(400, scanMs * 10)); } };

      // Once per conversation, 15 s after it opens. Counts and tag names only, never page content.
      const scheduleReport = () => {
        if (reportTimer || reportedPath === location.pathname) return;
        reportTimer = setTimeout(() => {
          reportTimer = 0; reportedPath = location.pathname;
          const path = [];
          for (let el = document.body; el && path.length < 16 && count(el) > 50;) {
            path.push(el.localName + (el === scroller ? '*' : '') + ':' + count(el) + '/' + el.childElementCount + '/' + Math.round(el.getBoundingClientRect().height));
            el = biggestKid(el);
          }
          report(count(document) + ' elements, ' + document.querySelectorAll('[' + OFF + '] *').length + ' hidden; ' + units.size +
                 ' pieces' + (offPath === null ? '' : ' (off)') + '; scroller ' + (scroller ? scroller.scrollHeight + 'px' : 'none') + '; scan ' + Math.round(scanMs) +
                 ' ms; path (tag:elements/children/height) ' + path.join(' > '));
        }, 15000);
      };

      const start = () => {
        const css = document.createElement('style');
        css.textContent = '[' + OFF + ']{min-height:var(--floatie-h)!important;box-sizing:border-box!important;' +
                          'margin-top:var(--floatie-mt)!important;margin-bottom:var(--floatie-mb)!important}' +
                          '[' + OFF + ']>*{display:none!important}';
        document.head.append(css);
        new MutationObserver(queue).observe(document.body, { childList: true, subtree: true });
        // Returning to a kept conversation may only flip its display, which the observer above doesn't see.
        setInterval(() => { if (!scroller && offPath !== location.pathname) queue(); }, 2000);
        scan();
      };
      if (document.body) start(); else document.addEventListener('DOMContentLoaded', start, { once: true });
    })();
    """#
}
