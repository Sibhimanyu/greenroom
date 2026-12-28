// Greenroom Lab page recorder (docs/specs/lab.md R52, Agent/PROTOCOL.md 6.23).
//
// Runs in an isolated world before the page's scripts, in every frame. It only listens and measures: passive listeners,
// no DOM change, no global the page can see. It reports through `labSend(json)`: one object or an array of them, each
// with `k` (the 6.23 kind), `t` (ms since 1970) and that kind's fields. What is typed is never sent.
(() => {
'use strict';
if (window.__lab) return;

// ---------------------------------------------------------------- platform, safe from a form's named children
const getter = (proto, name) => { const g = Object.getOwnPropertyDescriptor(proto, name).get; return n => g.call(n); };
const method = (proto, name) => { const f = proto[name]; return (n, ...a) => f.apply(n, a); };
const P = getter(Node.prototype, 'parentElement');
const tagOf = getter(Element.prototype, 'localName');
const kidsOf = getter(Element.prototype, 'children');
const nodesOf = getter(Node.prototype, 'childNodes');
const textOf = getter(Node.prototype, 'textContent');
const shadowOf = getter(Element.prototype, 'shadowRoot');
const attr = method(Element.prototype, 'getAttribute');
const matches = method(Element.prototype, 'matches');
const rectOf = method(Element.prototype, 'getBoundingClientRect');
const rootOf = method(Node.prototype, 'getRootNode');
const containsNode = method(Node.prototype, 'contains');
const compare = method(Node.prototype, 'compareDocumentPosition');
const query = (n, s) => n.nodeType === 1 ? Element.prototype.querySelector.call(n, s) : n.querySelector(s);
const queryAll = (n, s) => n.nodeType === 1 ? Element.prototype.querySelectorAll.call(n, s) : n.querySelectorAll(s);
const isTop = window === window.top;
const now = () => performance.timeOrigin + performance.now();
const stamp = ev => performance.timeOrigin + (ev.timeStamp > 0 && ev.timeStamp < 1e11 ? ev.timeStamp : performance.now());
const r1 = v => Math.round(v * 10) / 10;
const up = e => P(e) || (rootOf(e) instanceof ShadowRoot ? rootOf(e).host : null);
const style = e => getComputedStyle(e);

// ---------------------------------------------------------------- sending
let queue = [], sendTimer = 0;
function flush() {
  clearTimeout(sendTimer); sendTimer = 0;
  if (!queue.length) return;
  const batch = queue; queue = [];
  try { window.labSend(JSON.stringify(batch.length === 1 ? batch[0] : batch)); } catch (_) { /* no service */ }
}
function emit(k, fields, t = now(), urgent = false) {
  queue.push(Object.assign({ k, t }, fields));
  if (urgent || document.visibilityState === 'hidden') flush(); else if (!sendTimer) sendTimer = setTimeout(flush, 100);
}

// ---------------------------------------------------------------- what may be said: nothing typed
const secrets = new Set();          // what was typed on this page, lower case; kept here only
let typed = false;
const fresh = new WeakSet();        // nodes that appeared or changed since typing began: where an echo can be
const freshUp = new WeakSet();
function remember(value) {
  if (typeof value !== 'string') return;
  const v = value.trim().toLowerCase();
  if (v.length < 3 || v.length > 200) return;
  typed = true;
  if (secrets.size > 600) secrets.clear();
  secrets.add(v);
  for (const w of v.split(/[\s@.,;:/]+/)) if (w.length >= 4) secrets.add(w);
}
const urlWords = () => {
  const out = [];
  try {
    const u = new URL(location.href);
    for (const [k, v] of u.searchParams) if (/^(q|query|search|s|k|term|keywords?|text|email|name|user(name)?|phone)$/i.test(k) && v.length >= 3) out.push(v.toLowerCase());
  } catch (_) { /* about: */ }
  return out;
};
const isFresh = e => {
  if (freshUp.has(e)) return true;
  for (let n = e, i = 0; n && i < 8; n = up(n), i++) if (fresh.has(n)) return true;
  return false;
};
function cut(s, word) {
  let i;
  while ((i = s.toLowerCase().indexOf(word)) >= 0) s = s.slice(0, i) + '…' + s.slice(i + word.length);
  return s;
}
// Email addresses and runs of six or more digits in labels become "…": the same rule as the service's `mask`
// (Agent/src/web/clean.rs, PROTOCOL.md 6.23), applied here before the key is made, so that a personal part never
// splits one element between testers. Dates, times, year ranges and amounts stay. Keep the two alike.
const EMAIL = /[\p{L}\p{N}._%+-]+@[\p{L}\p{N}](?:[\p{L}\p{N}.-]*[\p{L}\p{N}-])?/gu;
const SEPARATORS = /^[\s\-.\u2010-\u2013]*$/;
function maskNumbers(c) {
  const runs = [];
  for (const m of c.matchAll(/[0-9]+/g)) {
    const g = [m.index, m.index + m[0].length], run = runs[runs.length - 1];
    if (run && SEPARATORS.test(c.slice(run[run.length - 1][1], g[0]))) run.push(g); else runs.push([g]);
  }
  const len = g => g[1] - g[0], num = g => Number(c.slice(g[0], g[1]));
  const joint = (a, b) => b[0] === a[1] + 1 && '-.\u2013'.includes(c[a[1]]) ? c[a[1]] : null;
  const year = g => len(g) === 4 && num(g) >= 1900 && num(g) <= 2100;
  const part = (g, max) => len(g) <= 2 && num(g) >= 1 && num(g) <= max;
  const date = (x, y, z) => joint(x, y) !== null && joint(x, y) === joint(y, z) &&
    (year(x) && part(y, 12) && part(z, 31) || year(z) && (part(x, 31) && part(y, 12) || part(x, 12) && part(y, 31)));
  const century = g => len(g) === 4 && /^(19|20)/.test(c.slice(g[0], g[1]));
  const amount = groups => /(?:[₹$€£¥]|Rs|Rs\.|INR|USD|EUR|GBP)$/.test(c.slice(0, groups[0][0]).replace(/\s+$/, '')) ||
    groups.length === 2 && groups[1][0] === groups[0][1] + 1 && c[groups[0][1]] === '.' && len(groups[1]) <= 2;
  let out = '', copied = 0;
  for (const run of runs) {
    const pieces = [[]];
    for (let k = 0; k < run.length;) {
      const kept = k + 3 <= run.length && date(run[k], run[k + 1], run[k + 2]) ? 3 : k + 2 <= run.length && century(run[k]) && century(run[k + 1]) ? 2 : 0;
      if (kept) { pieces.push([]); k += kept; } else pieces[pieces.length - 1].push(run[k++]);
    }
    for (const p of pieces) {
      if (p.reduce((n, g) => n + len(g), 0) < 6 || amount(p)) continue;
      out += c.slice(copied, p[0][0]) + '…';
      copied = p[p.length - 1][1];
    }
  }
  return out + c.slice(copied);
}
const redact = s => maskNumbers(s.replace(EMAIL, '…'));
/** Takes what was typed on this page out of a string. `el` is where it was read. */
function untype(s, el, heading) {
  if (!s) return '';
  if (secrets.size && el && isFresh(el)) for (const w of secrets) s = cut(s, w);
  if (heading) for (const w of urlWords()) s = cut(s, w);
  return s;
}
/** A label or heading as it may be said, and as keys are made from it. */
const scrub = (s, el, heading) => s ? untype(redact(s), el, heading) : '';
const squash = s => (s || '').replace(/\s+/g, ' ').trim();
const clip = s => squash(s).slice(0, 60);

// ---------------------------------------------------------------- text of an element
const SILENT = new Set(['script', 'style', 'noscript', 'template', 'textarea', 'select', 'input', 'iframe', 'object']);
const NUMBER = /^[\s\d.,+%()[\]]*\d[\s\d.,+%()[\]]*$/;
// Rich editors that draw what is typed in elements of their own.
const EDITORS = '.monaco-editor,.CodeMirror,.ace_editor';
const editable = e => e.isContentEditable === true || attr(e, 'role') === 'textbox' || matches(e, EDITORS);
/** The outermost editing area `e` is part of, or null. */
const editorOf = e => { let found = null; for (let n = e; n && tagOf(n) !== 'html'; n = up(n)) if (editable(n)) found = n; return found; };
const suggestions = new WeakSet(); // lists that opened under a field being typed in
const isList = e => suggestions.has(e) || attr(e, 'role') === 'listbox';
/** `visible`: only what is shown. `counters`: false leaves out parts that are only a number (badges). */
function gather(e, visible, counters, out, budget) {
  for (const n of nodesOf(e)) {
    if (out.length > budget) return;
    if (n.nodeType === 3) {
      const s = n.nodeValue;
      if (!counters && NUMBER.test(s)) continue;
      out.push(s); out.length_ = (out.length_ || 0) + s.length;
      if (out.length_ > 300) { out.length = budget + 1; return; }
    } else if (n.nodeType === 1) {
      const t = tagOf(n);
      if (SILENT.has(t) || editable(n)) continue;
      if (visible && n.checkVisibility && !n.checkVisibility({ visibilityProperty: true })) continue;
      if (!counters && NUMBER.test((textOf(n) || '').slice(0, 24)) && (textOf(n) || '').length < 24) continue;
      if (t === 'img') { out.push(' ', attr(n, 'alt') || '', ' '); continue; }
      gather(n, visible, counters, out, budget);
    }
  }
}
function textIn(e, visible, counters = true) {
  if (editable(e) || SILENT.has(tagOf(e))) return '';
  const out = [];
  gather(e, visible, counters, out, 80);
  return squash(out.join('')).slice(0, 400);
}
const byIds = (e, list) => {
  const root = rootOf(e);
  return squash((list || '').split(/\s+/).map(i => { const n = i && root.getElementById && root.getElementById(i); return n ? textIn(n, false) : ''; }).join(' '));
};
const isPassword = (() => {
  const seen = new WeakSet();
  return e => {
    if (tagOf(e) !== 'input') return false;
    if (seen.has(e)) return true;
    const yes = (attr(e, 'type') || '').toLowerCase() === 'password' || /password/i.test(attr(e, 'autocomplete') || '');
    if (yes) seen.add(e);
    return yes;
  };
})();
function labelOf(e, visible) {
  const root = rootOf(e), id = attr(e, 'id');
  let lab = null;
  if (id) lab = query(root, `label[for="${CSS.escape(id)}"]`);
  for (let n = P(e); !lab && n; n = P(n)) if (tagOf(n) === 'label') lab = n;
  return lab ? textIn(lab, visible) : '';
}
/** The label a person reads. A field is named by its label or placeholder, never by what is in it. */
function rawName(e, visible) {
  const t = tagOf(e);
  const aria = () => squash(attr(e, 'aria-label')) || byIds(e, attr(e, 'aria-labelledby'));
  if (t === 'input' || t === 'textarea' || t === 'select') {
    if (isPassword(e)) return 'password';
    const type = (attr(e, 'type') || '').toLowerCase();
    if (t === 'input' && /^(button|submit|reset)$/.test(type)) return aria() || squash(attr(e, 'value')) || type;
    return aria() || labelOf(e, visible) || squash(attr(e, 'placeholder') || attr(e, 'alt') || attr(e, 'title'));
  }
  if (t === 'img' || t === 'area') return aria() || squash(attr(e, 'alt') || attr(e, 'title'));
  if (t === 'iframe') return squash(attr(e, 'title') || attr(e, 'aria-label'));
  if ((t === 'body' || t === 'html') && !e.isContentEditable) return '';
  if (isList(e)) return aria(); // what it offers follows what was typed
  // A box that scrolls is not named after what happens to be in it.
  if (isPane(e)) return aria();
  if (editable(e)) return aria() || labelOf(e, visible) || squash(attr(e, 'data-placeholder') || attr(e, 'placeholder'));
  const own = aria() || textIn(e, visible);
  if (own) return own;
  const inner = query(e, '[aria-label],img[alt],svg title');
  return squash((inner && (attr(inner, 'aria-label') || attr(inner, 'alt') || textOf(inner))) || attr(e, 'title') || attr(e, 'alt'));
}
const COUNTS = 'items?|comments?|results?|replies|reply|likes?|votes?|points?|views?|new|unread|messages?|notifications?|reviews?|ratings?|left|in stock|followers?|answers?';
const maskText = s => s.toLowerCase()
  .replace(/\d{1,2}:\d{2}(:\d{2})?/g, '#')
  .replace(/\(\s*[\d.,]+[km+]?\s*\)|\[\s*[\d.,]+[km+]?\s*\]/g, ' ')
  .replace(/(?:[$€£₹¥]|rs\.?|usd|inr|eur)\s?\d[\d.,]*|\d[\d.,]*\s?(?:[$€£₹¥%])/g, '#')
  .replace(new RegExp(`\\b\\d[\\d.,]*[km+]?\\s+(?=(${COUNTS})\\b)`, 'g'), '')
  .replace(/\b\d+\s*(s|sec|secs|seconds?|m|min|mins|minutes?|h|hr|hrs|hours?|d|days?|w|weeks?|months?|years?)\s+ago\b/g, '# ago')
  .replace(/\s+/g, ' ').trim();

// ---------------------------------------------------------------- what stays the same about an element
const FRAMEWORK = /^[:«]|:r[0-9a-z]*:|«|^(ember|radix-|react-|mui-|headlessui-|mat-|cdk-|ui-id-|yui|ext-gen|gwt-|downshift-|floating-ui|tippy-|uid[-_]|__|el-id-|chakra-|bs-|svelte-|ng-)/i;
function generatedId(v) {
  if (!v || v.length > 80 || FRAMEWORK.test(v)) return true;
  if (/[0-9a-f]{8}-[0-9a-f]{4}-/i.test(v) || /\d{4,}/.test(v)) return true;
  // A styling library's mark, wherever it sits: what follows it is made up, digits or not.
  if (/(^|[-_:])(css|sc|jsx|emotion)[-_]/i.test(v)) return true;
  // Letters and digits mixed ("a8f3k2", "1xqwer") are a machine's; a word with a number after it ("step2") is not.
  return v.split(/[-_:.]+/).some(p => p.length >= 5 && /\d/.test(p) && /[a-z]/i.test(p) && !/^[a-z]+\d{1,3}$/i.test(p));
}
const stableId = e => { const v = attr(e, 'id'); return v && !generatedId(v) ? v : ''; };
const TEST_ATTRS = ['data-testid', 'data-test-id', 'data-test', 'data-qa', 'data-cy', 'data-automation-id', 'data-automationid'];
const DATA_IDS = ['data-id', 'data-item-id', 'data-itemid', 'data-product-id', 'data-productid', 'data-sku', 'data-asin', 'data-post-id', 'data-story-id', 'data-row-key', 'data-key', 'data-entity-id'];
const firstAttr = (e, list, ok) => { for (const a of list) { const v = attr(e, a); if (v && v.length <= 120 && (!ok || ok(v))) return a + '=' + v; } return ''; };
const fieldTags = new Set(['input', 'select', 'textarea']);
const LOCALE = /^\/(en|fr|de|es|it|pt|nl|ja|zh|ko|ru|ar|he|hi|ta|te|bn|ur|fa|tr|pl|sv|da|nb|fi|cs|el|th|vi|id|ms|uk|ro|hu)([-_][a-z]{2,4})?(?=\/|$)/i;
const hrefCache = new Map();
/** An address without what differs between people: language, campaign and session parts. '' when it goes nowhere. */
function normHref(h) {
  if (!h || h === '#' || /^\s*(javascript|data|blob):/i.test(h)) return '';
  if (h[0] === '#') return h; // within this page, whatever its address carries
  const person = /^\s*(mailto|tel|sms):/i.exec(h);
  if (person) return person[1].toLowerCase() + ':';
  const key = location.href + ' ' + h;
  let out = hrefCache.get(key);
  if (out !== undefined) return out;
  try {
    const u = new URL(h, document.baseURI);
    const keep = [];
    for (const [k, v] of u.searchParams) {
      if (/^(utm_|fbclid|gclid|msclkid|_ga|_gl|mc_|ref|referrer|sid|session|sessionid|token|auth|sig|signature|ts|timestamp|cb|_|lang|hl|locale|spm|trk|tracking)/i.test(k)) continue;
      if (v.length > 24 && /\d/.test(v) || /^\d{10,}$/.test(v)) continue;
      keep.push(k + '=' + v);
    }
    const path = u.pathname.replace(LOCALE, '') || '/';
    const route = u.hash.length > 1 ? u.hash : '';
    out = (u.host === location.host ? '' : u.protocol + '//' + u.host) + path + (keep.length ? '?' + keep.sort().join('&') : '') + route;
  } catch (_) { out = h; }
  if (hrefCache.size > 20000) hrefCache.clear();
  hrefCache.set(key, out);
  return out;
}
const hrefOf = e => tagOf(e) === 'a' || tagOf(e) === 'area' ? attr(e, 'href') || '' : '';
const controlOf = e => tagOf(e) === 'label' ? Object.getOwnPropertyDescriptor(HTMLLabelElement.prototype, 'control').get.call(e) : null;
/** [how, value]: an identity the page's author gave the element, the same in every language and layout. */
function strong(e) {
  let v = firstAttr(e, TEST_ATTRS, s => !FRAMEWORK.test(s));
  if (v) return ['t', v];
  if (fieldTags.has(tagOf(e))) {
    const n = attr(e, 'name');
    if (n && !generatedId(n)) return ['f', /^(radio|checkbox)$/i.test(attr(e, 'type') || '') ? n + '=' + (attr(e, 'value') || '') : n];
  }
  v = stableId(e);
  if (v) return ['i', v];
  v = normHref(hrefOf(e));
  if (v) return ['h', v];
  v = firstAttr(e, DATA_IDS, s => !FRAMEWORK.test(s));
  if (v) return ['d', v];
  const c = attr(e, 'aria-controls');
  if (c && !generatedId(c)) return ['c', c];
  if (fieldTags.has(tagOf(e))) {
    const fill = attr(e, 'autocomplete');
    if (fill && !/^(on|off|new-|one-time)/i.test(fill)) return ['a', fill + '=' + (attr(e, 'type') || '')];
  }
  const field = controlOf(e);
  if (field && field !== e) { const s = strong(field); if (s) return ['l', s.join(':')]; }
  return null;
}
const roleOf = e => {
  const r = attr(e, 'role');
  if (/^(textbox|searchbox|combobox)$/.test(r || '')) return r;
  if (editable(e) && !fieldTags.has(tagOf(e))) return 'textbox';
  if (suggestions.has(e)) return 'listbox';
  if (r) return r;
  const t = tagOf(e);
  if (t === 'a') return hrefOf(e) ? 'link' : '';
  if (t === 'button' || t === 'summary') return 'button';
  if (t === 'select') return 'combobox';
  if (t === 'textarea') return 'textbox';
  if (t === 'input') {
    const ty = (attr(e, 'type') || 'text').toLowerCase();
    return isPassword(e) ? 'password' : /^(button|submit|reset|image)$/.test(ty) ? 'button' : /^(checkbox|radio)$/.test(ty) ? ty : ty === 'range' ? 'slider' : 'textbox';
  }
  if (/^h[1-6]$/.test(t)) return 'heading';
  if (t === 'img') return 'image';
  return '';
};

// ---------------------------------------------------------------- where it is: region, list item, path
const LANDMARK = new Set(['header', 'nav', 'main', 'footer', 'aside', 'form', 'dialog']);
const LANDMARK_ROLES = new Set(['banner', 'navigation', 'main', 'complementary', 'contentinfo', 'search', 'form', 'dialog', 'alertdialog', 'tablist', 'menu', 'toolbar', 'tabpanel']);
const ITEM_TAGS = new Set(['li', 'tr', 'article']);
const ITEM_ROLES = new Set(['listitem', 'row', 'article', 'option']);
const newPass = () => ({ region: new Map(), item: new Map(), sib: new Map(), nth: new Map(), tags: new Map(), heads: new Map(), key: new Map(), text: new Map(), pos: new Map() });
const memo = (map, k, make) => { let v = map.get(k); if (v === undefined) { v = make(); map.set(k, v); } return v; };

function region(e, pass) {
  const p = up(e);
  if (!p || tagOf(p) === 'body' || tagOf(p) === 'html') return '';
  return memo(pass.region, p, () => {
    const t = tagOf(p), role = attr(p, 'role'), id = stableId(p) || firstAttr(p, TEST_ATTRS, s => !FRAMEWORK.test(s));
    const own = LANDMARK.has(t) || LANDMARK_ROLES.has(role) || id ? (LANDMARK.has(t) ? t : LANDMARK_ROLES.has(role) ? role : '') + (id ? '#' + id : '') : '';
    const above = region(p, pass);
    return own ? (above ? above.split('/').slice(-3).concat(own).join('/') : own) : above;
  });
}
const sameTag = (parent, tag, pass) => memo(memo(pass.sib, parent, () => new Map()), tag, () => ({ list: Array.prototype.filter.call(kidsOf(parent), k => tagOf(k) === tag), counts: {} }));
function itemValue(n, type) {
  switch (type) {
    case 'data': return firstAttr(n, DATA_IDS, s => !FRAMEWORK.test(s));
    case 'id': return stableId(n);
    case 'href': { const a = tagOf(n) === 'a' ? n : query(n, 'a[href]:not([href="#"])'); return a ? normHref(attr(a, 'href')) : ''; }
    case 'img': { const i = query(n, 'img[src]'); const s = i ? (attr(i, 'src') || '') : ''; return s.startsWith('data:') ? '' : s.split(/[?#]/)[0].split('/').pop(); }
    case 'head': { const h = query(n, 'h1,h2,h3,h4,h5,h6,[role=heading],th,caption,legend,dt'); return h ? maskText(redact(textIn(h, false))) : ''; }
    default: { const c = query(n, 'td,span,p,strong,b,div'); return maskText(redact(textIn(c || n, false, false))).slice(0, 80); }
  }
}
const looksRepeated = (n, parent, pass) => {
  if (ITEM_TAGS.has(tagOf(n)) || ITEM_ROLES.has(attr(n, 'role')) || firstAttr(n, DATA_IDS)) return true;
  if (LANDMARK.has(tagOf(n)) || !kidsOf(n).length) return false;
  const sib = sameTag(parent, tagOf(n), pass);
  if (sib.list.length < 2) return false;
  // The same class, or built the same way (frameworks may give every row a class of its own).
  const count = of => sib.list.reduce((m, k) => m.set(of(k), (m.get(of(k)) || 0) + 1), new Map());
  const classes = sib.cls || (sib.cls = count(k => attr(k, 'class') || ''));
  if (attr(n, 'class') && classes.get(attr(n, 'class')) >= 2) return true;
  const build = k => Array.prototype.slice.call(kidsOf(k), 0, 8).map(tagOf).join();
  if (kidsOf(n).length < 2) return !attr(n, 'class') && classes.get('') >= 2;
  const builds = sib.builds || (sib.builds = count(build));
  return builds.get(build(n)) >= 2;
};
/** What sets this list item apart from its siblings ('' when it is no list item or nothing does). */
function itemIdent(n, pass) {
  return memo(pass.item, n, () => {
    const parent = P(n) || rootOf(n);
    if (!parent || parent.nodeType === 9 || tagOf(n) === 'body') return '';
    const holder = parent.nodeType === 1 ? parent : parent.host;
    if (!looksRepeated(n, holder, pass)) return '';
    const sib = parent.nodeType === 1 ? sameTag(parent, tagOf(n), pass) : { list: [n], counts: {} };
    for (const type of ['data', 'id', 'href', 'img', 'head', 'text']) {
      const v = itemValue(n, type);
      if (!v) continue;
      const counts = sib.counts[type] || (sib.counts[type] = sib.list.reduce((m, k) => { const x = itemValue(k, type); return m.set(x, (m.get(x) || 0) + 1); }, new Map()));
      if (counts.get(v) === 1) return type + ':' + v;
    }
    return '';
  });
}
function items(e, pass, most) {
  const out = [];
  for (let n = up(e), i = 0; n && i < 10 && out.length < most; n = up(n), i++) {
    const id = itemIdent(n, pass);
    if (id) out.push(id);
  }
  return out;
}
function nth(e, pass) {
  const p = P(e) || rootOf(e);
  const map = memo(pass.nth, p, () => {
    const seen = {}, m = new Map();
    for (const k of (p.nodeType === 1 ? kidsOf(p) : p.children)) { const t = tagOf(k); m.set(k, seen[t] = (seen[t] || 0) + 1); }
    return m;
  });
  return map.get(e) || 1;
}
/** Outermost first. */
function pathOf(e, pass) {
  const out = [];
  for (let n = e; n && tagOf(n) !== 'html'; n = up(n)) out.push(tagOf(n) + ':' + nth(n, pass));
  return out.reverse();
}
/** A path that no other element has: list items go by what they hold, the rest by their place. */
function uniquePath(e, pass) {
  const out = [];
  for (let n = e; n && tagOf(n) !== 'body' && tagOf(n) !== 'html'; n = up(n)) {
    const id = itemIdent(n, pass);
    out.push(tagOf(n) + (id ? '{' + id + '}' : ':' + nth(n, pass)) + (P(n) ? '' : '^'));
    const own = stableId(n);
    if (own && n !== e && queryAll(rootOf(n), '#' + CSS.escape(own)).length === 1) { out.push('#' + own); break; }
  }
  return out.reverse().join('/');
}

// ---------------------------------------------------------------- headings
const HEADS = 'h1,h2,h3,h4,h5,h6,[role=heading],legend,caption';
const headsIn = (root, pass) => memo(pass.heads, root, () => Array.prototype.filter.call(queryAll(root, HEADS), h => !editable(h)));
function context(e, pass) {
  // The heading of the card or row it is in, else the last heading before it.
  for (let n = up(e), i = 0; n && i < 6; n = up(n), i++) {
    if (!itemIdent(n, pass)) continue;
    const h = query(n, HEADS);
    if (h && !containsNode(h, e) && h !== e) return h;
    break;
  }
  for (let at = e; at;) {
    const root = rootOf(at), list = headsIn(root, pass);
    let lo = 0, hi = list.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (compare(at, list[mid]) & Node.DOCUMENT_POSITION_PRECEDING) lo = mid + 1; else hi = mid; }
    while (--lo >= 0) if (!containsNode(list[lo], at)) return list[lo];
    at = root instanceof ShadowRoot ? root.host : null;
  }
  return null;
}

// ---------------------------------------------------------------- the key
function hash(s) {
  let a = 0x811c9dc5, b = 0x01000193 ^ s.length;
  for (let i = 0; i < s.length; i++) { const c = s.charCodeAt(i); a = Math.imul(a ^ c, 0x01000193); b = Math.imul(b ^ c, 0x85ebca6b); b = (b << 13) | (b >>> 19); }
  return (a >>> 0).toString(36).padStart(7, '0') + (b >>> 0).toString(36).padStart(7, '0');
}
const frameAddress = () => isTop ? '' : location.href;
/** Which embedded page: its address without the query, which changes from load to load. */
const frameKind = h => normHref(h).split(/[?#]/)[0];
const frameIdentity = (() => {
  let known = null;
  return () => {
    if (isTop) return '';
    if (known !== null) return known;
    let which = window.name && !generatedId(window.name) ? window.name : '';
    try { // twins of the same address, told apart where the parent may be read
      const own = window.frameElement;
      if (own) {
        const twins = Array.prototype.filter.call(own.ownerDocument.querySelectorAll('iframe'), f => attr(f, 'src') === attr(own, 'src'));
        if (twins.length > 1) which += '#' + twins.indexOf(own);
      }
    } catch (_) { /* another site */ }
    return (known = frameKind(location.href) + '|' + which);
  };
})();
const textKey = (e, pass) => memo(pass.text, e, () => {
  if (fieldTags.has(tagOf(e))) return redact(rawName(e, false));
  if (isList(e)) return '';
  const own = squash(attr(e, 'aria-label'));
  let s = own || textIn(e, false, false) || rawName(e, false);
  // A count at the end of a menu entry or tab ("Inbox 12").
  if (/(^|\/)(nav|header|tablist|menu|toolbar)/.test(region(e, pass))) s = s.replace(/\s+\d+\+?$/, '');
  return maskText(scrub(s, e));
});
const CONTROL = 'a[href],button,input,select,textarea,summary,label,option,h1,h2,h3,h4,h5,h6,[role],[onclick],[tabindex]';
/** Elements of one tag in one root, grouped by the identity asked for. */
function group(e, pass, how, of) {
  const root = rootOf(e), tag = tagOf(e);
  const byHow = memo(memo(pass.tags, root, () => new Map()), tag + ' ' + how, () => {
    const m = new Map();
    for (const x of queryAll(root, CSS.escape(tag))) { const v = of(x); if (v) { const l = m.get(v); if (l) l.push(x); else m.set(v, [x]); } }
    return m;
  });
  return byHow.get(of(e)) || [e];
}
const manyOf = (e, pass) => memo(memo(pass.tags, rootOf(e), () => new Map()), tagOf(e) + ' count', () => queryAll(rootOf(e), CSS.escape(tagOf(e))).length);
/**
 * A short hash of what stays the same between testers and layouts, unique on the page. The first letter says how sure
 * it is: s the page's own name for it, n its label, i its place in a known list item, p its bare place.
 */
function keyOf(e, pass) {
  return memo(pass.key, e, () => {
    const root = rootOf(e);
    const where = [frameIdentity(), root instanceof ShadowRoot ? keyOf(root.host, pass) : '', tagOf(e), attr(e, 'role') || '', tagOf(e) === 'input' ? (isPassword(e) ? 'password' : attr(e, 'type') || '') : ''];
    // Each step adds a part only while something else on the page would get the same key.
    const settle = (letter, parts, peers, steps) => {
      let left = peers.filter(x => x !== e);
      for (const step of steps) {
        if (!left.length) break;
        const mine = step(e);
        parts.push(mine);
        left = left.filter(x => step(x) === mine);
      }
      if (left.length) return placed(parts, e, pass);
      return letter + hash(JSON.stringify(parts));
    };
    const place = x => region(x, pass) + '|' + (items(x, pass, 1)[0] || '');
    const outer = x => items(x, pass, 3).join('|');
    const own = x => { const s = strong(x); return s ? s.join(':') : ''; };
    const s = strong(e);
    const label = x => maskTextRaw(x, pass);
    if (s) {
      // Links repeat (menus, cards, footers), so they always carry their place.
      const parts = [...where, s.join(':')];
      let peers = group(e, pass, 'strong', own);
      if (s[0] === 'h') { parts.push(place(e)); peers = peers.filter(x => place(x) === parts[parts.length - 1]); }
      return settle('s', parts, peers, s[0] === 'h' ? [shape, label, outer] : [place, shape, label, outer]);
    }
    // The only button (field, switch) of its kind in a list item that is known without words: the same in every language.
    const sole = soleOf(e, pass);
    if (sole) return settle('s', [...where, sole], group(e, pass, 'sole', x => strong(x) ? '' : soleOf(x, pass)), [label, outer, place]);
    const control = matches(e, CONTROL) || style(e).cursor === 'pointer';
    const leaf = !kidsOf(e).length;
    const many = manyOf(e, pass) > 3000;
    const text = (control || leaf) && !/^(body|html)$/.test(tagOf(e)) ? textKey(e, pass) : '';
    if (text && text.length <= 80 && !many) {
      const peers = control ? group(e, pass, 'text', x => strong(x) ? '' : textKey(x, pass))
        : group(e, pass, 'leaf', x => !kidsOf(x).length && textOf(x).length < 200 ? textKey(x, pass) : '');
      const parts = [...where, text, place(e)];
      return settle('n', parts, peers.filter(x => place(x) === parts[parts.length - 1]), [label, x => headText(context(x, pass)), shape, outer]);
    }
    return placed(where, e, pass);
  });
}
const ALONE = 'button,input,select,textarea,[role=button],[role=switch],[role=checkbox],[role=menuitem]';
function soleOf(e, pass) {
  if (!matches(e, ALONE)) return '';
  for (let n = up(e), i = 0; n && i < 8; n = up(n), i++) {
    const id = itemIdent(n, pass);
    if (!id) continue;
    if (!/^(data|id|href|img):/.test(id)) return '';
    const same = x => tagOf(x) === tagOf(e) && attr(x, 'role') === attr(e, 'role') && attr(x, 'type') === attr(e, 'type');
    return Array.prototype.filter.call(queryAll(n, CSS.escape(tagOf(e))), same).length === 1 ? region(e, pass) + '|' + id : '';
  }
  return '';
}
/** The kinds of elements around and inside it, without their places: the same after a reorder, in any language. */
const shape = e => {
  let out = kidsOf(e).length ? tagOf(kidsOf(e)[0]) : '';
  for (let n = e, i = 0; n && i < 7 && tagOf(n) !== 'body'; n = up(n), i++) out += '<' + tagOf(n);
  return out;
};
const maskTextRaw = (e, pass) => fieldTags.has(tagOf(e)) ? '' : scrub(rawName(e, false), e).toLowerCase();
/** i: a place inside a list item known by what it holds (a reorder keeps it). p: a bare place. */
function placed(parts, e, pass) {
  const path = uniquePath(e, pass);
  return (path.includes('{') ? 'i' : 'p') + hash(JSON.stringify([parts, path]));
}
const headText = h => h ? maskText(redact(textIn(h, false))) : '';

function printOf(e, pass = newPass()) {
  const secret = isPassword(e);
  const head = secret ? null : context(e, pass);
  const href = hrefOf(e) || (P(e) && tagOf(P(e)) === 'a' ? hrefOf(P(e)) : '');
  return {
    key: keyOf(e, pass),
    tag: tagOf(e),
    role: roleOf(e),
    name: secret ? 'password' : clip(scrub(rawName(e, true), e, /^h[1-6]$/.test(tagOf(e)))),
    ctx: head ? clip(scrub(textIn(head, true), head, true)) : '',
    id: secret ? '' : untype(stableId(e), e),
    href: untype(href.slice(0, 2000), e),
    path: pathOf(e, pass),
    frame: frameAddress(),
  };
}

// ---------------------------------------------------------------- finding it again
const openRoots = new Set([document]);
function everyElement() {
  const out = [];
  const walk = root => {
    for (const e of queryAll(root, '*')) { out.push(e); const s = shadowOf(e); if (s) { watch(s); walk(s); } }
  };
  walk(document);
  return out;
}
/**
 * The element a print describes, or 'unsure'. Never a guess: {el, how} only when exactly one element answers to it.
 * Pure: reads the page, changes nothing.
 */
function find(print) {
  const pass = newPass(), unsure = why => ({ el: null, unsure: true, why });
  if (frameKind(print.frame || '') !== frameKind(frameAddress())) return unsure('other frame');
  const all = everyElement().filter(e => tagOf(e) === print.tag);
  const sameName = e => clip(scrub(rawName(e, true), e)) === print.name;
  const keyed = all.filter(e => keyOf(e, pass) === print.key);
  if (keyed.length === 1) {
    const e = keyed[0];
    // A place can be taken by something else when the page differs.
    if (print.key[0] === 'i' && !sameName(e)) return unsure('same place, other content');
    if (print.key[0] !== 'p') return { el: e, how: 'key' };
    if (!sameName(e) || pathOf(e, pass).join() !== (print.path || []).join()) return unsure('same place, other content');
    // Among twins a bare place says nothing: they may have changed places.
    const cls = attr(e, 'class');
    if (all.some(x => x !== e && attr(x, 'class') === cls && sameName(x))) return unsure('one of several alike');
    return { el: e, how: 'key' };
  }
  if (keyed.length > 1) return unsure('several');
  if (print.id) {
    const list = all.filter(e => stableId(e) === print.id && sameName(e));
    if (list.length === 1) return { el: list[0], how: 'id' };
  }
  if (print.href && print.name) {
    const want = normHref(print.href);
    const list = all.filter(e => want && normHref(hrefOf(e)) === want && sameName(e) && headText(context(e, pass)) === maskText(print.ctx));
    if (list.length === 1) return { el: list[0], how: 'href' };
  }
  return unsure('not found');
}

// ---------------------------------------------------------------- what a pointer or key is on
const CONTROLS = 'a[href],area[href],button,input,select,textarea,label,summary,option,video,audio,[role=button],[role=link],[role=tab],[role=menuitem],[role=menuitemcheckbox],[role=menuitemradio],[role=checkbox],[role=radio],[role=switch],[role=option],[role=combobox],[role=treeitem],[role=slider],[role=gridcell][tabindex]';
const MAYBE = '[onclick],[tabindex="0"]';
const chainOf = ev => ev.composedPath().filter(n => n && n.nodeType === 1);
/** The element a press on `chain[0]` acts on, and whether it can be acted on at all. */
function target(chain) {
  const raw = chain[0];
  if (!raw) return null;
  const editor = editorOf(raw);
  if (editor) return { el: editor, active: true };
  let found = null;
  for (const n of chain) {
    const t = tagOf(n);
    if (t === 'body' || t === 'html') break;
    if (matches(n, CONTROLS) || matches(n, MAYBE) && !query(n, 'a[href],button,input,select')) { found = n; break; }
  }
  let pointer = null;
  for (const n of chain) {
    if (n === found) break;
    const t = tagOf(n);
    if (t === 'body' || t === 'html') break;
    if (style(n).cursor !== 'pointer') break;
    pointer = n; // the cursor is inherited: keep the outermost that still has it
  }
  if (found && pointer && !chain.slice(chain.indexOf(pointer) + 1, chain.indexOf(found) + 1).every(n => style(n).cursor === 'pointer')) return { el: pointer, active: true };
  if (!found && pointer) found = pointer;
  if (!found) {
    // A drawing is one thing, not its strokes.
    const svg = chain.find(n => tagOf(n) === 'svg');
    return { el: svg || raw, active: false };
  }
  const off = matches(found, ':disabled') || attr(found, 'aria-disabled') === 'true';
  return { el: found, active: !off };
}
function boxOf(e, x, y, raw) {
  let r = rectOf(e);
  const holds = q => x >= q.left - 1 && x <= q.right + 1 && y >= q.top - 1 && y <= q.bottom + 1;
  if (!holds(r) && raw) {
    // An inline link around a picture has a line's box only.
    let l = r.left, t = r.top, rr = r.right, b = r.bottom;
    for (let n = raw; n && n !== e; n = up(n)) { const q = rectOf(n); l = Math.min(l, q.left); t = Math.min(t, q.top); rr = Math.max(rr, q.right); b = Math.max(b, q.bottom); }
    r = { left: l, top: t, right: rr, bottom: b, width: rr - l, height: b - t };
  }
  return r;
}

// ---------------------------------------------------------------- did anything answer a click
let pending = null, lastInput = -1e9, lastPointerChange = -1e9, lastUserScroll = -1e9;
const noise = new WeakMap(); // node -> {sig: {n, t}}: what changes by itself
function noted(node, sig) {
  let m = noise.get(node);
  if (!m) noise.set(node, m = new Map());
  let v = m.get(sig);
  const t = performance.now();
  if (!v) { if (m.size > 30) return; m.set(sig, v = { n: 0, t: 0, first: t }); }
  if (t - v.t > 50) v.n++;
  v.t = t;
}
const restless = (node, sig) => { const m = noise.get(node), v = m && m.get(sig); return !!v && (v.n >= 2 || performance.now() - v.t < 6000); };
/** A clock or ticker: several times, closer together than a second and a half. */
const ticking = (node, sig) => { const m = noise.get(node), v = m && m.get(sig); return !!v && v.n >= 3 && (v.t - v.first) / (v.n - 1) < 1500; };
function signatures(rec) {
  const t = rec.target.nodeType === 1 ? rec.target : P(rec.target);
  if (!t) return [];
  // By kind, not class (a carousel's classes change as it turns); in the body, where unrelated things land, both.
  const desc = n => n.nodeType !== 1 ? '#' : /^(body|html)$/.test(tagOf(t)) ? tagOf(n) + '.' + (attr(n, 'class') || '').split(' ')[0] : tagOf(n);
  if (rec.type === 'childList') return [[t, '+' + desc(rec.addedNodes[0] || rec.removedNodes[0] || t)]];
  const s = rec.type === 'attributes' ? '@' + rec.attributeName : '#';
  return P(t) && !/^(body|html)$/.test(tagOf(P(t))) ? [[t, s], [P(t), desc(t) + s]] : [[t, s]];
}
const near = (a, b) => {
  const seen = [];
  for (let n = a, i = 0; n && i < 5 && !/^(body|html|main)$/.test(tagOf(n)); n = up(n), i++) seen.push(n);
  for (let n = b, i = 0; n && i < 5; n = up(n), i++) if (seen.includes(n)) return true;
  return false;
};
const shown = e => !!e && (!e.checkVisibility || e.checkVisibility({ visibilityProperty: true }));
const DRESSING = /focus|ripple|hover|pressed|waves|touch|keyboard|clicked/i;
const QUIET_TAGS = /^(script|style|link|meta|noscript|template|source|base)$/;
function substance(n, parent, p) {
  if (n.nodeType === 3) return /\S/.test(n.nodeValue) && shown(parent);
  if (n.nodeType !== 1 || QUIET_TAGS.test(tagOf(n))) return false;
  const empty = !/\S/.test(textOf(n) || '') && !query(n, 'img,input,button,a,svg,video,canvas,iframe') && !/^(img|input|button|svg|video|canvas|iframe|hr)$/.test(tagOf(n));
  if (empty && containsNode(p.el, parent)) return false; // a ripple inside what was pressed
  if (!n.isConnected) return shown(parent) && !empty;
  if (!shown(n)) return false;
  const r = rectOf(n);
  if (r.width <= 2 || r.height <= 2) return Array.prototype.some.call(kidsOf(n), k => { const q = rectOf(k); return q.width > 2 && q.height > 2; });
  return true;
}
function isAnswer(rec, p) {
  const t = rec.target.nodeType === 1 ? rec.target : P(rec.target);
  if (!t) return rec.type === 'childList';
  if (document.head && containsNode(document.head, t)) return tagOf(t) === 'title';
  if (rec.type === 'attributes') {
    const a = rec.attributeName, was = rec.oldValue, is = attr(t, a);
    if (was === is || a === 'tabindex' || a === 'aria-describedby' || /^data-(focus|hover|ripple|analytics|gtm|track|ga-|clicked|ved|sentry)/.test(a)) return false;
    if (a === 'class') {
      const x = new Set((was || '').split(/\s+/).filter(Boolean)), y = new Set((is || '').split(/\s+/).filter(Boolean));
      const diff = [...x].filter(c => !y.has(c)).concat([...y].filter(c => !x.has(c)));
      return diff.some(c => !DRESSING.test(c));
    }
    if (a === 'style' || a === 'hidden' || a === 'open' || a === 'disabled' || a.startsWith('aria-')) return true;
    return shown(t);
  }
  if (rec.type === 'characterData') return rec.oldValue !== rec.target.nodeValue && shown(t);
  // The same thing drawn again is no answer.
  if (rec.addedNodes.length === rec.removedNodes.length && rec.addedNodes.length && Array.prototype.every.call(rec.addedNodes, (n, i) => same(n, rec.removedNodes[i]))) return false;
  return Array.prototype.some.call(rec.addedNodes, n => substance(n, t, p)) || Array.prototype.some.call(rec.removedNodes, n => substance(n, t, p));
}
const same = (a, b) => a.nodeType === b.nodeType && (a.nodeType === 3 ? a.nodeValue === b.nodeValue : a.nodeType === 1 && (textOf(a) || '').length < 5000 && a.isEqualNode(b));

let settledAt = Infinity;
const settle = () => { settledAt = Math.min(settledAt, performance.now() + 300); };
if (document.readyState === 'complete') settle(); else addEventListener('load', settle, { once: true, passive: true });
setTimeout(settle, 8000);
function onMutations(records) {
  layoutDirty();
  const t = performance.now();
  // A page being read in is not a page changing by itself.
  const byItself = !pending && t > settledAt && t - lastInput > 1500 && t - lastPointerChange > 200;
  let looked = 0;
  for (const rec of records) {
    if (typed) markFresh(rec);
    if (rec.type === 'childList') for (const n of rec.addedNodes) if (n.nodeType === 1) { const s = shadowOf(n); if (s) watch(s); }
    if (byItself && looked < 100) { looked++; for (const [n, sig] of signatures(rec)) noted(n, sig); }
    else if (pending && !pending.changed && looked < 400) {
      looked++;
      const at = rec.target.nodeType === 1 ? rec.target : P(rec.target);
      // What changes by itself is no answer, unless it changes right at the press and beside it (a carousel's arrow).
      const own = signatures(rec);
      if (own.some(([n, sig]) => restless(n, sig))) {
        const atPress = t - pending.start < 40 || pending.clickedAt && t - pending.clickedAt < 40;
        if (!(atPress && at && near(pending.el, at) && !own.some(([n, sig]) => ticking(n, sig)))) continue;
      }
      if (isAnswer(rec, pending)) changed();
    }
  }
}
let typingIn = null, offered = [];
/** Something that changed while a field was typed in, to be looked at again: it may be its list of suggestions. */
function offer(n) {
  if (!typingIn || !n || n.nodeType !== 1 || offered.includes(n) || /^(html|body)$/.test(tagOf(n))) return;
  offered.push(n);
  if (offered.length > 12) offered.shift();
}
/** The open suggestion lists: what the focused field says it controls, and what changed and sits right under it. */
function openLists() {
  const field = deepActive();
  if (!field || !isField(field)) return [];
  const f = rectOf(field), out = [];
  for (const id of ((attr(field, 'aria-controls') || '') + ' ' + (attr(field, 'aria-owns') || '')).split(/\s+/)) {
    const root = rootOf(field), n = id && root.getElementById && root.getElementById(id);
    if (n) out.push(n);
  }
  // A wrapper with no size of its own holds the list that has one.
  const seen = offered.flatMap(n => (rectOf(n).height > 4 ? [n] : [...kidsOf(n)]));
  for (const n of seen) {
    if (!n.isConnected || out.includes(n) || containsNode(n, field) || !kidsOf(n).length) continue;
    const r = rectOf(n);
    if (r.height > 4 && r.top >= f.top && r.top <= f.bottom + 40 && r.left < f.right && r.right > f.left) out.push(n);
  }
  out.forEach(n => suggestions.add(n));
  return out;
}
function markFresh(rec) {
  if (typingIn && rec.type === 'childList' && rec.addedNodes.length) offer(rec.target);
  if (typingIn && rec.type === 'attributes' && /^(style|class|hidden)$/.test(rec.attributeName)) offer(rec.target);
  const lift = n => { for (let a = n, i = 0; a && i < 4; a = up(a), i++) freshUp.add(a); };
  if (rec.type === 'characterData') { const p = P(rec.target); if (p) { fresh.add(p); lift(p); } }
  else if (rec.type === 'childList') for (const n of rec.addedNodes) { const e = n.nodeType === 1 ? n : rec.target; if (e.nodeType === 1) { fresh.add(e); lift(e); } }
  else if (rec.type === 'attributes' && rec.attributeName !== 'class' && rec.attributeName !== 'style') fresh.add(rec.target);
}
const observer = new MutationObserver(onMutations);
function watch(root) {
  if (openRoots.has(root) && root !== document) return;
  openRoots.add(root);
  observer.observe(root, { subtree: true, childList: true, attributes: true, attributeOldValue: true, characterData: true, characterDataOldValue: true });
  if (root !== document) root.addEventListener('scroll', onScroll, { capture: true, passive: true });
}
const catchUp = () => { const r = observer.takeRecords(); if (r.length) onMutations(r); };

function changed() {
  if (!pending || pending.changed) return;
  pending.changed = performance.now() - pending.start;
  if (pending.clicked) conclude();
}
function conclude(leaving) {
  const p = pending;
  if (!p || !p.clicked) return;
  pending = null;
  clearTimeout(p.timer);
  let what = p.changed || leaving ? 'changed' : p.focused ? 'focused' : 'nothing';
  // A canvas or a closed component can answer without the page changing: say nothing rather than "nothing".
  if (what === 'nothing' && p.blind) return;
  emit('answer', { of: p.of, what, ms: Math.round(p.changed || performance.now() - p.start) });
}
const blindTo = e => /^(canvas|video|audio|embed|object)$/.test(tagOf(e)) || tagOf(e).includes('-') && !shadowOf(e) && !kidsOf(e).length;
function expect(el, t) {
  catchUp();
  if (pending) conclude();
  pending = { of: t, el, start: performance.now(), changed: 0, focused: false, clicked: false, timer: 0, blind: blindTo(el) };
}
function confirmClick() {
  if (!pending) return;
  const p = pending;
  p.clicked = true;
  p.clickedAt = performance.now();
  catchUp();
  if (pending !== p) return;
  if (p.changed) conclude(); else p.timer = setTimeout(() => { catchUp(); if (pending === p) conclude(); }, Math.max(100, 1500 - (performance.now() - p.start)));
}
const evidence = () => { if (pending && performance.now() - pending.start < 1500) { catchUp(); changed(); } };

// ---------------------------------------------------------------- clicks
let press = null, last = null;
function sendClick(c) {
  if (c.sent) return;
  c.sent = true;
  const again = last && last.key === c.print.key && c.t - last.t < 600 && Math.hypot(c.x - last.x, c.y - last.y) < 30;
  last = { key: c.print.key, t: c.t, x: c.x, y: c.y, n: again ? last.n + 1 : 1 };
  if (hovering) hovering.clicked = true;
  emit('click', { el: c.print, at: c.at, xy: c.xy, button: c.button, n: last.n, active: c.active, rect: c.rect }, c.t, true);
  confirmClick();
}
function capture(found, raw, x, y, t, button) {
  const began = performance.now();
  const r = boxOf(found.el, x, y, raw);
  const unit = v => Math.round(Math.min(1, Math.max(0, v)) * 10000) / 10000;
  const c = {
    el: found.el, t, x, y, button, active: found.active, sent: false,
    at: x === null ? [0.5, 0.5] : [unit(r.width ? (x - r.left) / r.width : 0.5), unit(r.height ? (y - r.top) / r.height : 0.5)],
    rect: [r1(r.left + scrollX), r1(r.top + scrollY), r1(r.width), r1(r.height)],
  };
  if (x === null) { c.x = r.left + r.width / 2; c.y = r.top + r.height / 2; }
  c.xy = [r1(c.x + scrollX), r1(c.y + scrollY)];
  expect(found.el, t); // before the print is made: what the page does from here on is its answer
  c.print = printOf(found.el);
  ourTime(began);
  return c;
}
function onPointerDown(ev) {
  if (!ev.isTrusted) return;
  lastInput = performance.now();
  lastUserScroll = -1e9;
  if (ev.pointerType === 'mouse') calibrate(ev);
  if (!ev.isPrimary || ev.button > 2 || ev.button < 0) return;
  const chain = chainOf(ev);
  chain.forEach(n => { const s = shadowOf(n); if (s) watch(s); });
  const found = target(chain);
  if (!found) return;
  press = capture(found, chain[0], ev.clientX, ev.clientY, stamp(ev), ['left', 'middle', 'right'][ev.button]);
  press.id = ev.pointerId;
  press.slack = ev.pointerType === 'touch' ? 12 : 6;
  // A native list opens on the way down and may swallow the way up.
  if (tagOf(found.el) === 'select') { sendClick(press); press = null; }
}
function onPointerUp(ev) {
  if (!ev.isTrusted || !press || ev.pointerId !== press.id) return;
  lastInput = performance.now();
  const c = press; press = null;
  if (Math.hypot(ev.clientX - c.x, ev.clientY - c.y) <= c.slack) sendClick(c); else pending = null;
}
function dropPress() { if (press) { press = null; pending = null; } }
function onContextMenu(ev) { if (ev.isTrusted && press && press.button === 'right') { sendClick(press); press = null; } }
function onKeyDown(ev) {
  if (!ev.isTrusted) return;
  lastInput = performance.now();
  if (/^(Arrow|Page|Home|End| )/.test(ev.key)) lastUserScroll = lastInput;
  const enter = ev.key === 'Enter', space = ev.key === ' ';
  if (!enter && !space || ev.repeat || ev.ctrlKey || ev.metaKey || ev.altKey || ev.isComposing) return;
  const chain = chainOf(ev), e = chain[0];
  if (!e || e.isContentEditable) return;
  const t = tagOf(e), type = (attr(e, 'type') || '').toLowerCase(), role = attr(e, 'role') || '';
  const activates = t === 'a' && hrefOf(e) ? enter
    : t === 'button' || t === 'summary' || t === 'input' && /^(button|submit|reset|image)$/.test(type) ? true
    : t === 'input' && /^(checkbox|radio)$/.test(type) ? space
    : /^(button|link|menuitem|menuitemcheckbox|menuitemradio|tab|checkbox|radio|switch|option|treeitem)$/.test(role) && t !== 'input' && t !== 'textarea';
  if (!activates || matches(e, ':disabled') || attr(e, 'aria-disabled') === 'true') return;
  sendClick(capture({ el: e, active: true }, null, null, null, stamp(ev), 'key'));
}

// ---------------------------------------------------------------- hover
let hovering = null, pointerAt = '';
function endHover() {
  const h = hovering;
  hovering = null;
  if (!h) return;
  clearTimeout(h.timer);
  const ms = Math.min(performance.now(), h.moved + 5000) - h.start;
  if (h.print && h.counted && !h.clicked && ms > 400) emit('hover', { el: h.print, ms: Math.round(ms) }, h.t);
}
function onPointerOver(ev) {
  if (ev.pointerType === 'touch') return;
  const found = target(chainOf(ev));
  const el = found && (found.active || matches(found.el, CONTROLS)) ? found.el : null;
  if (hovering && hovering.el === el) return;
  lastPointerChange = performance.now();
  endHover();
  if (!el) return;
  // A page scrolling under a resting pointer is not a person looking at something.
  const byHand = ev.screenX + ',' + ev.screenY !== pointerAt;
  hovering = { el, t: stamp(ev), start: performance.now(), moved: performance.now(), counted: byHand, clicked: !!(press && press.el === el), print: null, timer: 0 };
  const h = hovering;
  h.timer = setTimeout(() => { if (hovering === h && el.isConnected && h.counted && !h.clicked) { const b = performance.now(); h.print = printOf(el); ourTime(b); } }, 400);
}
function onPointerMove(ev) {
  if (press && ev.pointerId === press.id && Math.hypot(ev.clientX - press.x, ev.clientY - press.y) > press.slack) dropPress();
  if (ev.pointerType === 'touch') return;
  const at = ev.screenX + ',' + ev.screenY;
  if (at !== pointerAt) {
    pointerAt = at;
    if (hovering) {
      hovering.moved = performance.now();
      if (!hovering.counted && performance.now() - hovering.start > 50) { hovering.counted = true; hovering.start = performance.now(); hovering.t = stamp(ev); const h = hovering; h.timer = setTimeout(() => { if (hovering === h && !h.clicked) h.print = printOf(h.el); }, 400); }
    }
    calibrate(ev);
  }
}
function onPointerOut(ev) { if (!ev.relatedTarget) endHover(); }

// ---------------------------------------------------------------- fields
let field = null;
const isField = e => editable(e) || tagOf(e) === 'textarea' || tagOf(e) === 'select' || tagOf(e) === 'input' && !/^(button|submit|reset|image|hidden)$/i.test(attr(e, 'type') || '');
const deepActive = () => { let a = document.activeElement; while (a && shadowOf(a) && shadowOf(a).activeElement) a = shadowOf(a).activeElement; return a; };
function filled(e) {
  if (e.isContentEditable) return /\S/.test(textOf(e) || '');
  const type = (attr(e, 'type') || '').toLowerCase();
  if (type === 'checkbox' || type === 'radio') return !!e.checked;
  return !!e.value;
}
function leaveField() {
  const f = field;
  field = null;
  if (!f) return;
  const secret = isPassword(f.el);
  // The count of key presses would give a password's length away.
  emit('field', { el: f.print, what: 'leave', ms: Math.round(performance.now() - f.start), edits: secret ? 0 : f.edits, erased: secret ? 0 : f.erased, filled: filled(f.el) });
}
function onFocusIn(ev) {
  let e = chainOf(ev)[0];
  if (!e) return;
  typingIn = e;
  if (pending && e !== pending.el && !containsNode(e, pending.el) && !containsNode(pending.el, e)) pending.focused = true;
  e = editorOf(e) || e;
  if (pending && isField(e) && (e === pending.el || containsNode(pending.el, e) || tagOf(pending.el) === 'label')) pending.focused = true;
  if (field && field.el === e) return;
  leaveField();
  if (!isField(e)) return;
  field = { el: e, print: printOf(e), start: performance.now(), edits: 0, erased: 0 };
  emit('field', { el: field.print, what: 'enter' }, stamp(ev));
}
function onFocusOut() {
  offered = [];
  layoutDirty();
  if (!field) return;
  const f = field;
  // Leaving the window keeps the field focused: not leaving the field.
  setTimeout(() => { if (field === f && (!f.el.isConnected || deepActive() !== f.el && !containsNode(f.el, deepActive() || document.body))) leaveField(); }, 0);
}
function onInput(ev) {
  const e = chainOf(ev)[0];
  if (!e || !ev.isTrusted) { evidence(); return; }
  if (ev.type === 'input') {
    lastInput = performance.now();
    const type = (attr(e, 'type') || '').toLowerCase();
    if (!/^(checkbox|radio|range|color)$/.test(type) && tagOf(e) !== 'select') remember(e.isContentEditable ? textOf(e) : e.value);
    if (field && (field.el === e || containsNode(field.el, e))) { field.edits++; if (/^delete/.test(ev.inputType || '')) field.erased++; }
  }
  evidence();
}

// ---------------------------------------------------------------- the view
let zoomSeen = 0, chrome_ = null, mouseSample = null;
const ZOOMS = [0.25, 0.33, 0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4, 5];
const zoom = () => {
  if (zoomSeen) return zoomSeen;
  const z = innerWidth ? outerWidth / innerWidth : 1;
  const step = ZOOMS.find(s => Math.abs(s - z) / s < 0.03);
  return step || 1;
};
/** Real mouse events say where the page sits in the window, and how large a page pixel is on screen. */
function calibrate(ev) {
  if (!ev.isTrusted || !isTop || !window.visualViewport) return;
  const s = visualViewport.scale, a = mouseSample;
  if (a && a.s === s && Math.abs(ev.clientX - a.cx) > 120) {
    const z = (ev.screenX - a.sx) / ((ev.clientX - a.cx) * s);
    const step = ZOOMS.find(q => Math.abs(q - z) / q < 0.03);
    if (step) zoomSeen = step;
  }
  if (!a || a.s !== s || Math.abs(ev.clientX - a.cx) > 120) mouseSample = { cx: ev.clientX, sx: ev.screenX, s };
  const z = zoom() * s;
  const x = ev.screenX - (ev.clientX - visualViewport.offsetLeft) * z - screenX;
  const y = ev.screenY - (ev.clientY - visualViewport.offsetTop) * z - screenY;
  // Rounding of the event's whole pixels aside, a new place means the window's frame changed.
  if (x >= -2 && y >= -2 && x < 500 && y < 500 && (!chrome_ || Math.abs(chrome_.x - x) > 1.5 || Math.abs(chrome_.y - y) > 1.5)) chrome_ = { x: Math.round(x), y: Math.round(y) };
}
function onScreen(left, top, width, height) {
  const z = zoom(), s = visualViewport.scale;
  let dx, dy;
  if (chrome_) { dx = chrome_.x; dy = chrome_.y; } else { dx = Math.max(0, (outerWidth - innerWidth * z) / 2); dy = Math.max(0, outerHeight - innerHeight * z - dx); }
  const ox = screen.availLeft < 0 || screen.availLeft >= screen.width / 2 ? screen.availLeft : 0;
  const oy = screen.availTop < 0 || screen.availTop > 200 ? screen.availTop : 0;
  const q = v => Math.round(v * 100000) / 100000;
  return [q((screenX + dx - ox + left * s * z) / screen.width), q((screenY + dy - oy + top * s * z) / screen.height), q(width * s * z / screen.width), q(height * s * z / screen.height)];
}
const onTop = () => document.visibilityState === 'visible' && document.hasFocus();
const pageSize = () => { const d = document.scrollingElement || document.documentElement; return [d.scrollWidth, d.scrollHeight]; };
let lastView = '';
function sendView(t = now()) {
  if (!isTop || !document.documentElement || !window.visualViewport) return;
  const v = visualViewport;
  if (!v.width || !v.height) return;
  const fields = { rect: [r1(v.pageLeft), r1(v.pageTop), r1(v.width), r1(v.height)], page: pageSize(), screen: onScreen(0, 0, v.width, v.height), on: onTop() };
  const sig = JSON.stringify(fields);
  if (sig === lastView) return;
  lastView = sig;
  emit('view', fields, t, !fields.on);
}
/** At once, then at most every 100 ms, the last one stamped when the change happened. */
function throttle(run) {
  let timer = 0, ran = -1e9, at = 0;
  return t => {
    at = t || now();
    if (timer) return;
    const wait = ran + 100 - performance.now();
    if (wait <= 0) { ran = performance.now(); run(at); }
    else timer = setTimeout(() => { timer = 0; ran = performance.now(); run(at); }, wait);
  };
}
const viewSoon = throttle(sendView);
let boxes = new WeakMap();
function boxState(e) {
  let b = boxes.get(e);
  if (b) return b;
  b = { last: '', print: null, sent: -1e9, soon: null };
  b.soon = throttle(t => sendBox(e, b, t));
  boxes.set(e, b);
  return b;
}
/** `told`: part of a layout, which says where every box stands even if nobody moved it. */
function sendBox(e, b, t, told) {
  if (!e.isConnected) return;
  // A box that moves by itself is not worth ten lines a second.
  if (!told && performance.now() - lastInput > 2500 && performance.now() - lastUserScroll > 2500 && performance.now() - b.sent < 1000) return;
  const root = e === (document.scrollingElement || document.documentElement);
  const r = root ? { left: 0, top: 0, right: innerWidth, bottom: innerHeight } : rectOf(e);
  const left = Math.max(0, r.left), top = Math.max(0, r.top), right = Math.min(innerWidth, r.right), bottom = Math.min(innerHeight, r.bottom);
  const inSight = right > left && bottom > top;
  if (!inSight && !told) return;
  // One print for as long as the box lives: its views and the layout must name it alike.
  if (!b.print) { const s = performance.now(); b.print = printOf(e); ourTime(s); }
  const fields = { box: b.print, rect: [r1(e.scrollLeft), r1(e.scrollTop), e.clientWidth, e.clientHeight], page: pageSize(), on: onTop() };
  if (isTop && inSight) fields.screen = onScreen(left - visualViewport.offsetLeft, top - visualViewport.offsetTop, right - left, bottom - top);
  const sig = JSON.stringify([fields.rect, fields.screen]);
  if (sig === b.last && !told) return;
  b.last = sig;
  b.sent = performance.now();
  emit('view', fields, t);
}
function onScroll(ev) {
  const t = stamp(ev), e = ev.target;
  layoutDirty();
  const doc = document.scrollingElement || document.documentElement;
  const whole = e === document || e === doc;
  const user = performance.now() - lastUserScroll < 300 || performance.now() - lastInput < 1500;
  const node = whole ? doc : e;
  if (!node || node.nodeType !== 1 || fieldTags.has(tagOf(node)) || node.isContentEditable) return;
  if (pending && performance.now() - lastUserScroll > 1600) { if (!restless(node, 'scroll') || near(pending.el, node)) evidence(); }
  else if (!user) noted(node, 'scroll');
  if (whole && isTop) viewSoon(t); else boxState(node).soon(t);
}
const onWheel = () => { lastUserScroll = performance.now(); };

// ---------------------------------------------------------------- layout
const LAYOUT = 'a[href],button,input:not([type=hidden]),select,textarea,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[role=radio],[role=switch],[role=heading],h1,h2,h3,h4,h5,h6,section,iframe,'
  + '[role=textbox],[role=searchbox],[role=combobox],[role=listbox],[contenteditable]:not([contenteditable=false]),' + EDITORS;
const PANES = /^(div|section|article|main|aside|nav|ul|ol|table|tbody)$/;
const isPane = e => PANES.test(tagOf(e)) && !/^(button|link|tab|menuitem|option|row|listitem)$/.test(attr(e, 'role') || '') && scrolls(e, new Map());
/** Holds more than it shows, and can be scrolled to it. */
function scrolls(e, clips) {
  if (e.scrollHeight <= e.clientHeight + 4 && e.scrollWidth <= e.clientWidth + 4 || !e.clientHeight || !e.clientWidth) return false;
  if (e === document.documentElement || e === document.scrollingElement || fieldTags.has(tagOf(e)) || editorOf(e)) return false;
  const c = styleOf(e, clips);
  return c.scroller || c.clip && (e.scrollTop > 0 || e.scrollLeft > 0);
}
const styleOf = (n, clips) => memo(clips, n, () => {
  const s = style(n);
  return { fixed: s.position === 'fixed' || s.position === 'sticky', clip: s.overflowX !== 'visible' || s.overflowY !== 'visible', scroller: /auto|scroll/.test(s.overflowX + s.overflowY) };
});
let layoutTimer = 0, layoutDue = 0, dirtySince = 0, lastPass = -1e9, passCost = 0, lastLayout = '';
function layoutDirty() {
  const t = performance.now();
  if (!dirtySince) dirtySince = t;
  // After 400 ms of quiet, or 2.5 s of none; and never more often than keeps this under half a percent of the CPU.
  const due = Math.max(Math.min(t + 400, dirtySince + 2500), lastPass + Math.max(700, passCost * 200));
  if (layoutTimer) { layoutDue = due; return; }
  layoutDue = due;
  layoutTimer = setTimeout(layoutTick, due - t);
}
function layoutTick() {
  layoutTimer = 0;
  if (performance.now() < layoutDue - 20) { layoutTimer = setTimeout(layoutTick, layoutDue - performance.now()); return; }
  if (document.visibilityState === 'visible') sendLayout();
}
function sendLayout() {
  if (!document.body) return;
  const began = performance.now();
  dirtySince = 0;
  lastPass = began;
  const pass = newPass();
  const found = [];
  const vh = innerHeight, vw = innerWidth;
  const clips = new Map();
  const lists = new Set(openLists());
  for (const e of everyElement()) {
    const box = scrolls(e, clips);
    if (!box && !matches(e, LAYOUT) && !lists.has(e)) continue;
    const r = rectOf(e);
    if (r.width < 2 || r.height < 2 || r.right + scrollX <= 0 || r.bottom + scrollY <= 0) continue;
    const far = r.bottom < 0 ? -r.bottom : r.top > vh ? r.top - vh : r.right < 0 || r.left > vw ? vh : 0;
    found.push({ e, r, far: box || lists.has(e) || editable(e) ? -1 : far, order: found.length, box });
  }
  // Boxes and what is typed into first, then what is in view.
  found.sort((a, b) => a.far - b.far || a.order - b.order);
  const els = [], told = [];
  for (const f of found) {
    if (els.length >= 400) break;
    const e = f.e, r = f.r;
    if (e.checkVisibility && !e.checkVisibility({ visibilityProperty: true, opacityProperty: true })) continue;
    if (P(e) && P(e).isContentEditable) continue;
    // Cut away by a box it sits in, or held in place on screen.
    let fixed = false, gone = false;
    for (let n = e; n && tagOf(n) !== 'body' && tagOf(n) !== 'html'; n = up(n)) {
      const c = styleOf(n, clips);
      if (c.fixed) fixed = true;
      // Rows a box can be scrolled to are listed: the box's view says whether they were seen.
      if (c.clip && !c.scroller && n !== e) { const q = c.rect || (c.rect = rectOf(n)); if (r.right <= q.left + 1 || r.left >= q.right - 1 || r.bottom <= q.top + 1 || r.top >= q.bottom - 1) { gone = true; break; } }
    }
    if (gone) continue;
    let el, x = r.left, y = r.top, w = r.width, h = r.height;
    if (f.box) {
      const b = boxState(e);
      el = b.print || (b.print = printOf(e, pass));
      // The part that scrolls, inside the border: the measure its view uses.
      x += e.clientLeft; y += e.clientTop; w = e.clientWidth; h = e.clientHeight;
      told.push([e, b]);
    } else el = printOf(e, pass);
    if (tagOf(e) === 'iframe') el.href = attr(e, 'src') || '';
    const item = { el, rect: [r1(x + scrollX), r1(y + scrollY), r1(w), r1(h)], fixed };
    if (f.box) item.scroll = true;
    els.push(item);
    if (performance.now() - began > 250) break; // a very large page: what is in view came first
  }
  passCost = performance.now() - began;
  ourTime(began);
  const sig = hash(JSON.stringify(els.map(x => [x.el.key, x.el.name, x.rect.map(Math.round), x.fixed])));
  if (sig === lastLayout) return;
  lastLayout = sig;
  // The many empty frames of a page (ads, trackers) have nothing to place.
  if (!isTop && !els.length) return;
  const t = now();
  for (const [e, b] of told) sendBox(e, b, t, true);
  emit('layout', { els }, t);
}

// ---------------------------------------------------------------- long tasks
const ours = [];
function ourTime(since) { ours.push([since, performance.now()]); if (ours.length > 20) ours.shift(); }
if (isTop && window.PerformanceObserver) {
  try {
    new PerformanceObserver(list => {
      for (const l of list.getEntries()) {
        const end = l.startTime + l.duration;
        const mine = ours.reduce((s, [a, b]) => s + Math.max(0, Math.min(b, end) - Math.max(a, l.startTime)), 0);
        if (l.duration - mine >= 200) emit('health', { what: 'slow', ms: Math.round(l.duration - mine) }, performance.timeOrigin + l.startTime);
      }
    }).observe({ type: 'longtask', buffered: true });
  } catch (_) { /* not measured */ }
}

// ---------------------------------------------------------------- listening
const listen = (on, types, fn) => types.split(' ').forEach(t => on.addEventListener(t, fn, { capture: true, passive: true }));
watch(document);
listen(window, 'pointerdown', onPointerDown);
listen(window, 'pointerup', onPointerUp);
listen(window, 'pointercancel dragstart', dropPress);
listen(window, 'contextmenu', onContextMenu);
listen(window, 'pointermove', onPointerMove);
listen(window, 'pointerover', onPointerOver);
listen(window, 'pointerout', onPointerOut);
listen(window, 'keydown', onKeyDown);
listen(window, 'wheel touchmove', onWheel);
listen(window, 'scroll', onScroll);
listen(window, 'focusin', onFocusIn);
listen(window, 'focusout', onFocusOut);
listen(window, 'input change', onInput);
listen(window, 'toggle play pause copy hashchange popstate fullscreenchange', ev => { if (ev.type !== 'toggle' || ev.target.nodeType === 1) evidence(); });
listen(window, 'load transitionend animationend', () => layoutDirty());
listen(window, 'resize', ev => { layoutDirty(); viewSoon(stamp(ev)); });
listen(window, 'focus', ev => viewSoon(stamp(ev)));
listen(window, 'blur', ev => {
  if (ev.target !== window) return;
  const t = stamp(ev);
  // Focus moving into a frame of this page is not the window going behind.
  setTimeout(() => { if (!document.hasFocus()) { evidence(); endHover(); dropPress(); } viewSoon(t); }, 0);
});
if (window.visualViewport) listen(visualViewport, 'resize scroll', ev => viewSoon(stamp(ev)));
listen(document, 'visibilitychange', ev => {
  if (document.visibilityState === 'hidden') { endHover(); dropPress(); sendView(stamp(ev)); flush(); }
  else { sendView(stamp(ev)); layoutDirty(); }
});
let address = location.href;
function moved() {
  if (location.href === address) return;
  address = location.href;
  evidence();
  endHover();
  // A new visit: its view and layout are sent again, after the service has heard of it.
  setTimeout(() => { lastView = ''; lastLayout = ''; last = null; boxes = new WeakMap(); sendView(); layoutDirty(); }, 150);
}
if (window.navigation) {
  listen(window.navigation, 'navigate', () => evidence());
  listen(window.navigation, 'currententrychange', () => setTimeout(moved, 0));
}
listen(window, 'pagehide', () => {
  endHover();
  leaveField();
  conclude(true);
  flush();
});
listen(window, 'pageshow', ev => { if (ev.persisted) { lastView = ''; lastLayout = ''; sendView(); layoutDirty(); } });
listen(document, 'DOMContentLoaded', () => { sendView(); layoutDirty(); });
setInterval(() => { moved(); if (document.visibilityState === 'visible') sendView(); }, 400);
if (document.readyState !== 'loading') { sendView(); layoutDirty(); }

window.__lab = { find, print: e => printOf(e), flush, layout: () => { lastLayout = ''; sendLayout(); flush(); } };
})();
