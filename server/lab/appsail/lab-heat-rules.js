'use strict';
// The heatmaps of one device's take (docs/specs/lab-web.md LW8), worked out without any I/O from the raw files a view-only person may not read.
// The answer is built field by field: numbers this file has checked, and page titles. Nothing else of a raw file (no key, element name,
// address, page problem, app or typed text) is ever copied into it. The numbers are Lab's Mac app's:
//   clicks and pointer   LabPointerRules.swift, LabHeatmapRules.swift (a position weighs the seconds to the next one, at most 2), LabHeatmapRender.swift
//                        (clicks from events.json when the pointer log has none)
//   places               LabWebPageRules.swift (which page was in front when, and which visits were the same page)
//   inputOff             LabHeatDataRules.swift (LabInputRules.wasOff)
// Every file is read as untrusted input: what cannot be read counts as not there.

const DWELL_CAP_MS = 2000;
const LAST_SAMPLE_MS = 100;
const MAX_POINTER = 20000;
const MAX_CLICKS = 20000;
const MAX_PLACES = 1000;
const MAX_T = 7 * 24 * 3600 * 1000;
// Bounds on the work a made-up log can cause. A real take is far below them.
const MAX_WEB_EVENTS = 100000;
const MAX_ACTIVITY = 20000;
const MAX_VISITS = 1000;
const MAX_ELEMENTS = 500;          // per layout
const MAX_FEATURES = 1000;         // per visit
const ALIKE = 0.6;
const UNALIKE = 0.5;

const isObject = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const list = (v) => (Array.isArray(v) ? v : []);
const str = (v) => (typeof v === 'string' ? v : null);
const isNum = (v) => typeof v === 'number' && Number.isFinite(v);
const ms = (v) => (isNum(v) && v >= 0 && v <= MAX_T ? Math.round(v) : null);
const inPicture = (x, y) => isNum(x) && isNum(y) && x >= 0 && x <= 1 && y >= 0 && y <= 1;
const round3 = (v) => Math.round(v * 1000) / 1000;
const order = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
const json = (text) => {
  if (typeof text !== 'string') return null;
  try { return JSON.parse(text.replace(/^\uFEFF/, '')); } catch (_) { return null; }
};
function thinned(all, max) {
  if (all.length <= max) return all;
  return Array.from({ length: max }, (_, i) => all[Math.floor((i * all.length) / max)]);
}

// ---- the pointer
function point(t, x, y) { const at = ms(t); return at !== null && inPicture(x, y) ? { t: at, x, y } : null; }
const parallel = (o) => (isObject(o) && Array.isArray(o.t) && Array.isArray(o.x) && Array.isArray(o.y) && o.t.length === o.x.length && o.t.length === o.y.length
  ? o.t.map((t, i) => point(t, o.x[i], o.y[i])).filter(Boolean).sort((a, b) => a.t - b.t) : []);
// {samples, clicks} of `Take N.<Device>.pointer.json`, with `events.json`'s clicks (seconds, not ms) when it has none.
function pointerOf(pointerText, eventsText) {
  const p = json(pointerText);
  const samples = parallel(p);
  let clicks = samples.length || isObject(p) ? parallel(p && p.clicks) : [];
  if (!clicks.length) {
    const e = json(eventsText);
    clicks = list(isObject(e) ? e.clicks : null).map((c) => (isObject(c) && isNum(c.t) ? point(c.t * 1000, c.x, c.y) : null)).filter(Boolean).sort((a, b) => a.t - b.t);
  }
  return { samples, clicks };
}
function dwell(samples) {
  const out = [];
  for (let i = 0; i < samples.length; i++) {
    const s = samples[i];
    const next = i + 1 < samples.length ? samples[i + 1].t : s.t + LAST_SAMPLE_MS;
    const held = Math.min(next, s.t + DWELL_CAP_MS) - s.t;
    if (held > 0) out.push([s.t, round3(s.x), round3(s.y), round3(held / 1000)]);
  }
  return out;
}

// ---- which page was in front
function webEventsOf(text) {
  const f = json(text);
  const out = [];
  const seen = new Set();
  for (const e of list(isObject(f) ? f.events : null).slice(0, MAX_WEB_EVENTS)) {
    if (!isObject(e) || !isNum(e.t) || Math.abs(e.t) > MAX_T || typeof e.kind !== 'string') continue;
    const same = JSON.stringify(e);   // the same message twice (a resend) counts once
    if (seen.has(same)) continue;
    seen.add(same);
    out.push({ ...e, t: Math.round(e.t), visit: str(e.visit) || '', tab: str(e.tab) });
  }
  return out.sort((a, b) => a.t - b.t);   // stable: one millisecond keeps the order it came in
}
function appsOf(text) {
  const f = json(text);
  return list(isObject(f) ? f.events : null).filter((a) => isObject(a) && a.kind === 'app' && isNum(a.t)).slice(0, MAX_ACTIVITY)
    .map((a) => ({ t: Math.round(a.t), browser: `${str(a.id) || ''} ${str(a.app) || ''}`.toLowerCase().includes('chrome') })).sort((a, b) => a.t - b.t);
}

function visitsOf(events, endMs) {
  const logs = new Map();
  const started = new Set();
  for (const e of events) {
    let v = logs.get(e.visit);
    if (!v) {
      if (logs.size >= MAX_VISITS) continue;
      logs.set(e.visit, (v = { id: e.visit, tab: e.tab, url: null, title: null, start: e.t, ended: false, layouts: [] }));
    }
    if (v.tab === null) v.tab = e.tab;
    if (e.kind === 'visit.start') { started.add(e.visit); v.start = Math.min(e.t, v.start); v.url = str(e.url); v.title = str(e.title); }
    else if (e.kind === 'layout') v.layouts.push(e);
  }
  return logs;
}

// The stretches during which one page was in front, in time order and never overlapping.
function frontOf(events, apps, visits, endMs) {
  let front = [];
  let current = null, behind = null, away = false, next = 0;
  const ended = new Set();
  const switchTo = (visit, t) => {
    if ((current && current.visit) === visit) return;
    if (current && t > current.start) front.push({ visit: current.visit, start: current.start, end: t });
    current = visit === null ? null : { visit, start: t };
  };
  // The page in front when another app took over is in front again when the browser returns, even if its own word for it was lost.
  const followApps = (upTo) => {
    for (; next < apps.length && apps[next].t <= upTo; next++) {
      const a = apps[next];
      if (!a.browser) {
        if (!away) { behind = current ? current.visit : behind; away = true; }
      } else if (away) {
        away = false;
        if (behind !== null && !ended.has(behind)) switchTo(behind, a.t);
        behind = null;
      }
    }
  };
  for (const e of events) {
    if (e.t > endMs) break;
    followApps(e.t);
    if (!visits.has(e.visit)) continue;
    if (e.kind === 'view' && !e.box) {
      if (e.on === false) { if (current && current.visit === e.visit) { behind = e.visit; switchTo(null, e.t); } }
      else if (!ended.has(e.visit)) switchTo(e.visit, e.t);
    } else if (e.kind === 'click' || e.kind === 'field') {
      if (!ended.has(e.visit)) switchTo(e.visit, e.t);
    } else if (e.kind === 'visit.end') {
      ended.add(e.visit);
      if (current && current.visit === e.visit) switchTo(null, e.t);
    } else if (e.kind === 'visit.start') {
      // A new page in the tab that was in front replaces it, even when the old page's end was lost.
      if (current && current.visit !== e.visit && e.tab !== null && visits.get(current.visit).tab === e.tab) switchTo(null, e.t);
    }
  }
  followApps(endMs);
  switchTo(null, endMs);
  // Another app in front takes precedence: the page may not have been told.
  const others = [];
  let other = null;
  for (const a of apps) {
    if (other !== null) { others.push([other, a.t]); other = null; }
    if (!a.browser) other = a.t;
  }
  if (other !== null && endMs > other) others.push([other, endMs]);
  const out = [];
  let first = 0;
  for (const span of front) {
    while (first < others.length && others[first][1] <= span.start) first++;
    let from = span.start;
    for (let i = first; i < others.length && others[i][0] < span.end; i++) {
      if (others[i][0] > from) out.push({ visit: span.visit, start: from, end: others[i][0] });
      from = Math.max(from, others[i][1]);
    }
    if (from < span.end) out.push({ visit: span.visit, start: from, end: span.end });
  }
  return out;
}

// ---- which visits were the same page
const TRACKING = new Set(['gclid', 'fbclid', 'msclkid', 'dclid', 'yclid', 'igshid', 'mc_cid', 'mc_eid', '_ga', '_gl', 'ref', 'ref_src', 'srsltid', '_hsenc', '_hsmi']);
const nameOfQuery = (q) => q.split('=')[0];
function addressOf(url) {
  if (url === null) return null;
  const scheme = url.indexOf('://');
  if (scheme < 0) return null;
  let rest = url.slice(scheme + 3), fragment = '', query = '';
  const hash = rest.indexOf('#');
  if (hash >= 0) { fragment = rest.slice(hash + 1); rest = rest.slice(0, hash); }
  const mark = rest.indexOf('?');
  if (mark >= 0) { query = rest.slice(mark + 1); rest = rest.slice(0, mark); }
  let [host, ...path] = rest.split('/');
  host = (host || '').toLowerCase().replace(/^www\./, '');
  path = path.filter(Boolean);
  if (path.length && ['index.html', 'index.htm', 'index.php'].includes(path[path.length - 1].toLowerCase())) path.pop();
  if (fragment.startsWith('/') || fragment.startsWith('!/')) {
    const q = fragment.indexOf('?');
    if (q >= 0) { query += (query ? '&' : '') + fragment.slice(q + 1); fragment = fragment.slice(0, q); }
    const steps = fragment.split('/').filter((s) => s && s !== '!');
    if (steps.length) path = path.concat('#', steps);
  }
  const parts = query.split('&').filter((q) => { const n = nameOfQuery(q).toLowerCase(); return q && !n.startsWith('utm_') && !TRACKING.has(n); }).sort(order);
  return { host, path, query: parts.join('&'), names: parts.map(nameOfQuery) };
}
const cleanTitle = (title) => {
  let t = (title || '').trim();
  const count = /^\([+-]?\d+\)/.exec(t);   // "(3) Inbox": a count of unread things, not another page
  if (count) t = t.slice(count[0].length).trim();
  return t || null;
};
function contentOf(visit) {
  const content = { heading: null, title: cleanTitle(visit.title), features: new Set() };
  let rank = 9, top = Infinity;
  for (const layout of visit.layouts) {
    for (const box of list(layout.els).slice(0, MAX_ELEMENTS)) {
      const el = isObject(box) ? box.el : null;
      if (!isObject(el) || typeof el.tag !== 'string') continue;
      const tag = el.tag.toLowerCase(), name = str(el.name) || '';
      if (name && content.features.size < MAX_FEATURES) content.features.add(`${tag}|${name.toLowerCase()}|${str(el.href) || ''}`);
      const r = tag === 'h1' ? 1 : tag === 'h2' ? 2 : 0;
      const rect = box.rect;
      if (r && name && box.fixed !== true && Array.isArray(rect) && rect.length === 4 && isNum(rect[1]) && (r < rank || (r === rank && rect[1] < top))) {
        rank = r; top = rect[1]; content.heading = name;
      }
    }
  }
  return content;
}
const sameAddress = (a, b) => !!a && !!b && a.host === b.host && a.query === b.query && a.path.join('/') === b.path.join('/');
// How alike a visit and a page are: a score, or null when they are not the same page.
function match(address, url, content, page) {
  const a = address, b = page.address;
  if (!a || !b) return url !== null && url === page.url ? 1 : null;
  if (a.host !== b.host || a.path.length !== b.path.length) return null;
  let hashed = false;
  for (let i = 0; i < a.path.length; i++) {
    if (a.path[i] === b.path[i]) continue;
    if (!/^[0-9a-f]{6}$/.test(a.path[i]) || !/^[0-9a-f]{6}$/.test(b.path[i])) return null;   // a token the recorder hashed
    hashed = true;
  }
  const c = page.content;
  const both = content.features.size > 0 && c.features.size > 0;
  let shared = 0;
  if (both) for (const f of content.features) if (c.features.has(f)) shared++;
  const overlap = both ? shared / Math.min(content.features.size, c.features.size) : 0;
  const headingsDiffer = content.heading !== null && c.heading !== null && content.heading !== c.heading;
  const titlesDiffer = content.title !== null && c.title !== null && content.title !== c.title;
  if (!hashed && a.query === b.query) {
    if (both && headingsDiffer && overlap < UNALIKE) return null;   // one address can show different things
    return both ? 2 + overlap : 2;
  }
  const namesFit = a.names.join('&') === b.names.join('&') || a.names.every((n) => b.names.includes(n)) || b.names.every((n) => a.names.includes(n));
  if (!namesFit || !both || headingsDiffer || titlesDiffer || (content.heading === null && content.title === null) || overlap < ALIKE) return null;
  return 1 + overlap;
}
// Map(visit id -> page), each page {title, first: [start, visit]}.
function pagesOf(visits) {
  const all = [...visits.values()].map((v) => ({ v, content: contentOf(v), address: addressOf(v.url) }));
  // Pages with the most to compare go first; visits with nothing to compare are placed last.
  all.sort((a, b) => b.content.features.size - a.content.features.size || order(a.v.id, b.v.id));
  const pages = [];
  const of = new Map();
  for (const { v, content, address } of all) {
    const found = pages.map((page) => ({ page, score: match(address, v.url, content, page) })).filter((x) => x.score !== null);
    const empty = content.features.size === 0;
    let into = null;
    if (empty && found.filter((x) => x.page.content.features.size > 0).length > 1) {
      // Several pages at this address and no layout: which one was shown cannot be told.
      into = pages.find((p) => p.content.features.size === 0 && sameAddress(p.address, address)) || null;
    } else {
      for (const x of found) if (!into || x.score > into.score) into = { ...x };
      into = into && into.page;
    }
    if (!into) { pages.push((into = { address, url: v.url, content: { ...content, features: new Set(content.features) }, first: [v.start, v.id] })); }
    else {
      for (const f of content.features) if (into.content.features.size < MAX_FEATURES) into.content.features.add(f);
      if (into.content.heading === null) into.content.heading = content.heading;
      if (into.content.title === null) into.content.title = content.title;
      if (v.start < into.first[0] || (v.start === into.first[0] && order(v.id, into.first[1]) < 0)) into.first = [v.start, v.id];
    }
    of.set(v.id, into);
  }
  return { pages: pages.sort((a, b) => a.first[0] - b.first[0] || order(a.first[1], b.first[1])), of };
}
// A title is shown to people who may not see where the tester went: one that is or holds an address is not used, and an email address in one
// is masked (the agent masks them too).
function shownName(title, n) {
  const t = (title || '').slice(0, 300).replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
  if (!t || /:\/\/|\bwww\./i.test(t) || /^[^\s/]+\.[a-z]{2,}(:\d+)?([/?#]\S*)?$/i.test(t) || /(^|\s)[^\s/]+\.[a-z]{2,}(:\d+)?\/\S*/i.test(t)) return 'Page ' + n;
  return Array.from(t.replace(/[^\s@]+@[^\s@]+\.[^\s@]+/g, '\u2026')).slice(0, 120).join('');
}

// [{id, name, spans, stillMs, clicks}] in the order first seen; [] when no website was recorded. `endMs` null: the last event.
function placesOf(webText, activityText, endMs, clicks) {
  const events = webEventsOf(webText);
  if (!events.length) return [];
  const apps = appsOf(activityText);
  const end = endMs !== null ? endMs : Math.max(0, events[events.length - 1].t, apps.length ? apps[apps.length - 1].t : 0);
  const visits = visitsOf(events, end);
  const { pages, of } = pagesOf(visits);
  const spans = new Map(pages.map((p) => [p, []]));
  const inOrder = [];
  for (const s of frontOf(events, apps, visits, end)) {
    const from = Math.max(0, s.start), to = s.end, page = of.get(s.visit);
    if (!(to > from) || !page) continue;
    const mine = spans.get(page), last = mine[mine.length - 1];
    if (last && from <= last[1]) last[1] = Math.max(last[1], to); else mine.push([from, to]);
    inOrder.push({ from, to, page });
  }
  // A click belongs to the page in front at its moment.
  const count = new Map();
  for (const c of clicks) {
    let lo = 0, hi = inOrder.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (inOrder[mid].to <= c.t) lo = mid + 1; else hi = mid; }
    if (lo < inOrder.length && inOrder[lo].from <= c.t) count.set(inOrder[lo].page, (count.get(inOrder[lo].page) || 0) + 1);
  }
  return pages.filter((p) => spans.get(p).length).slice(0, MAX_PLACES).map((page, i) => {
    const mine = spans.get(page);
    const longest = mine.reduce((a, b) => (b[1] - b[0] > a[1] - a[0] ? b : a));
    return { id: i + 1, name: shownName(page.content.title, i + 1), spans: mine, stillMs: Math.floor((longest[0] + longest[1]) / 2), clicks: count.get(page) || 0 };
  });
}

// ---- was the machine's input read
// The take's log names a machine by its id (`lab-session.json`); `lab-web.json` by its name in file names (LabTakeFiles.folderNames).
function idsOf(sessionText, folderName) {
  const f = json(sessionText);
  const used = new Set();
  const ids = new Set([folderName]);
  for (const d of list(isObject(f) ? f.devices : null).slice(0, 100)) {
    if (!isObject(d) || typeof d.name !== 'string') continue;
    const safe = d.name.replace(/[/:\\\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, '-').split(/\s+/).filter(Boolean).join(' ');
    const base = Array.from(safe).slice(0, 40).join('').replace(/^[\s.]+|[\s.]+$/g, '') || 'Device';
    let candidate = base;
    for (let n = 2; used.has(candidate.toLowerCase()); n++) candidate = `${base} (${n})`;
    used.add(candidate.toLowerCase());
    // The name in lab-web.json is cut to 80 and trimmed by lab-rules.js; a folder name is at most 45, so it arrives whole.
    if (candidate.normalize('NFC') === folderName.normalize('NFC') && typeof d.id === 'string') ids.add(d.id);
  }
  return ids;
}
function inputWasOff(logText, ids) {
  const j = json(logText);
  return list(Array.isArray(j) ? j : isObject(j) ? j.events : null).some((e) => {
    if (!isObject(e) || !ids.has(e.device) || !isObject(e.payload)) return false;
    const p = e.payload;
    if (e.kind === 'input.state') return p.status === 'off';
    if (e.kind === 'permission.denied') return p.detail === 'input';
    return e.kind === 'device.lost' && typeof p.reason === 'string' && p.reason.startsWith('input');
  });
}

const empty = () => ({ v: 1, places: [], clicks: [], pointer: [], inputOff: false });

// The answer for one device of one take. Each file is its text, or undefined when it is not there. `device` is its name in lab-web.json,
// `seconds` the take's length when lab-web.json says it.
function heat({ pointer, events, web, activity, log, session, device, seconds }) {
  const { samples, clicks } = pointerOf(pointer, events);
  return {
    v: 1,
    places: placesOf(web, activity, isNum(seconds) && seconds > 0 ? Math.round(seconds * 1000) : null, clicks),
    clicks: thinned(clicks, MAX_CLICKS).map((c) => [c.t, round3(c.x), round3(c.y)]),
    pointer: thinned(dwell(samples), MAX_POINTER),
    inputOff: inputWasOff(log, idsOf(session, String(device || ''))),
  };
}

module.exports = { heat, empty, pointerOf, MAX_POINTER, DWELL_CAP_MS };
