'use strict';
// Audience page. No frameworks. Everything from the server is put on the page
// with textContent, never as HTML.
(function () {
  // The server a code lives on (production first, then development) comes from shared/api.js, loaded here with a fresh ?t=.
  function need(src, have, next) {
    if (have()) return next();
    var s = document.createElement("script"); s.src = src + "?t=" + Date.now(); s.onload = next;
    s.onerror = function () { var a = document.getElementById("app"); if (a) a.innerHTML = '<p id="boot-msg">Couldn\u2019t load the page. Check your connection and reload.</p>'; };
    document.body.appendChild(s);
  }
  // shared/api.js (which server a code lives on) and rules.js (the live-truth rules), each with a fresh ?t=.
  need("/shared/api.js", function () { return window.GreenroomApi; }, function () { need("/ask/rules.js", function () { return window.AskRules; }, main); });
  return;
  function main() {
  var $ = function (id) { return document.getElementById(id); };
  var G = window.GRCode, AR = window.AskRules, body = document.body, root = document.documentElement;
  var store = {
    get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} },
  };

  function deviceId() {
    var id = store.get('gr.device');
    if (!id || !/^[A-Za-z0-9_-]{8,64}$/.test(id)) {
      var a = new Uint8Array(16);
      (window.crypto || window.msCrypto).getRandomValues(a);
      id = Array.prototype.map.call(a, function (b) { return ('0' + b.toString(16)).slice(-2); }).join('');
      store.set('gr.device', id);
    }
    return id;
  }
  var DEVICE = deviceId();

  // The page is served by the AppSail app itself (same origin); a call to the other app is cross-origin.
  // Its gateway answers CORS preflights without CORS headers, so every call is a "simple" request: a POST body is JSON sent as
  // text/plain, and there are no custom headers (the server reads the body as JSON whatever the type).
  // Production unless the code is only known to development (shared/api.js); set by join() before any call with a code.
  var Api = window.GreenroomApi;
  var API = Api.DEFAULT;
  var APP_HOSTS = G.SITE_HOSTS.concat(G.RETIRED_HOSTS);   // both AppSail apps, and the retired onslate address (old QR codes): a scanned link on any of them is ours
  Array.prototype.forEach.call(document.querySelectorAll('[data-site-host]'), function (el) { el.textContent = Api.siteHost(Api.SITE); });
  var ASSET = '?t=' + Date.now();

  function api(method, path, data) {
    return fetch(API + '/api' + path, {
      method: method, cache: 'no-store',
      headers: data ? { 'Content-Type': 'text/plain;charset=UTF-8' } : {},
      body: data ? JSON.stringify(data) : undefined,
    }).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) { return { status: r.status, body: j }; });
    });
  }

  function codeFromUrl() {
    return G.clean(location.hash.replace(/^#/, '') || new URLSearchParams(location.search).get('c') || '');
  }

  /* ---------- keyboard: keep the composer above it ---------- */
  function track() {
    var v = window.visualViewport;
    var kb = v ? Math.max(0, window.innerHeight - v.height - v.offsetTop) : 0;
    root.style.setProperty('--kb', Math.round(kb) + 'px');
    body.classList.toggle('kb', kb > 80);
  }
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', track);
    window.visualViewport.addEventListener('scroll', track);
  }
  /* ---------- the name: asked with the code, shown in the ask box (owner, 2026-12-15) ---------- */
  function savedName() { return (store.get('gr.name') || '').trim(); }
  function renderAsker() {
    var n = savedName();
    $('asker').textContent = n ? 'Asking as ' + n + '.' : 'Asking without a name.';
    $('nameEdit').textContent = n ? 'Change' : 'Add your name';
  }
  $('name').value = savedName();
  // Signed in to Greenroom on this browser and no name yet: use the account's name (they can still change it or clear it).
  if (!savedName() && window.fetch) fetch('/api/account/me', { cache: 'no-store', credentials: 'include' }).then(function (r) { return r.ok ? r.json() : null; }).then(function (me) {
    if (me && me.signedIn && me.name && !savedName()) { store.set('gr.name', String(me.name).trim().slice(0, 60)); $('name').value = savedName(); renderAsker(); }
  }).catch(function () {});
  $('name').addEventListener('input', function () { store.set('gr.name', $('name').value.trim()); });
  $('nameEdit').addEventListener('click', function () {
    $('name2').value = savedName(); $('namerow').hidden = false; $('name2').focus();
  });
  function nameDone() { store.set('gr.name', $('name2').value.trim()); $('name').value = savedName(); $('namerow').hidden = true; renderAsker(); }
  $('nameDone').addEventListener('click', nameDone);
  $('name2').addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); nameDone(); } });

  /* ---------- the code boxes ---------- */
  var boxes = [], msgTimer = null;
  var boxWrap = $('boxes');
  for (var i = 0; i < 6; i++) {
    var b = document.createElement('input');
    b.type = 'text'; b.maxLength = 6; b.inputMode = 'numeric'; b.autocomplete = i === 0 ? 'one-time-code' : 'off'; b.spellcheck = false;
    b.setAttribute('pattern', '[0-9 ]*'); b.setAttribute('autocorrect', 'off');
    b.setAttribute('aria-label', 'Character ' + (i + 1) + ' of 6');
    b.dataset.i = String(i);
    boxWrap.appendChild(b); boxes.push(b);
  }
  function getCode() { return boxes.map(function (x) { return x.value; }).join(''); }
  function fill(str, from) {
    var s = G.clean(str);
    for (var k = 0; k < s.length && from + k < 6; k++) boxes[from + k].value = s[k];
    boxes.forEach(function (x) { x.classList.toggle('has', !!x.value); });
    boxWrap.classList.remove('bad');
    var next = Math.min(from + s.length, 5);
    boxes[next].focus();
    if (getCode().length === 6) setTimeout(function () { submitCode(); }, 0);
  }
  function setBox(i, ch) { boxes[i].value = ch; boxes[i].classList.toggle('has', !!ch); }
  boxes.forEach(function (el, i) {
    el.addEventListener('input', function () {
      var v = G.clean(el.value);
      el.value = '';
      boxWrap.classList.remove('bad'); $('enter-msg').textContent = '';
      if (!v) { setBox(i, ''); return; }
      if (v.length === 1) setBox(i, '');
      fill(v, i);
    });
    el.addEventListener('keydown', function (e) {
      if (e.key === 'Backspace' && !el.value && i > 0) { e.preventDefault(); setBox(i - 1, ''); boxes[i - 1].focus(); }
      else if (e.key === 'ArrowLeft' && i > 0) { e.preventDefault(); boxes[i - 1].focus(); }
      else if (e.key === 'ArrowRight' && i < 5) { e.preventDefault(); boxes[i + 1].focus(); }
    });
    el.addEventListener('focus', function () { el.select(); });
    el.addEventListener('paste', function (e) {
      var t = (e.clipboardData || window.clipboardData).getData('text');
      e.preventDefault();
      var c = G.parseQr(t, [location.host].concat(APP_HOSTS));
      if (c) { boxes.forEach(function (x, k) { setBox(k, ''); }); fill(c, 0); } else fill(t, i);
    });
  });
  function setCode(c) { boxes.forEach(function (x, k) { setBox(k, c[k] || ''); }); }

  function say(text, bad) {
    $('enter-msg').textContent = text || '';
    $('enter-msg').classList.toggle('err', !!bad);
    boxWrap.classList.toggle('bad', !!bad);
  }

  function showEnter(message, bad) {
    $('room').hidden = true; $('ask-form').hidden = true; $('enter').hidden = false;
    body.classList.remove('in-room', 'closed');
    applyReactions(null); closeSheet(true);
    say(message, bad);
    document.title = 'Ask a question';
    if (!getCode()) boxes[0].focus();
  }
  function submitCode() {
    var c = getCode();
    if (c.length !== 6) { say('The code has six digits.', true); return; }
    join(c);
  }
  $('enter-form').addEventListener('submit', function (e) { e.preventDefault(); submitCode(); });

  /* ---------- the room ---------- */
  var code = null, timer = null, live = null, sseOpen = false, voted = {}, busy = false, everyone = false;
  var seenV = null;   // the view version of the last list read (events carry the same number)
  var lastEvt = 0, wd = null, reopen = null, attempt = 0, wasDown = false;   // the stream's watchdog
  var room = null, gate = { kind: 'open', closed: false }, demo = false;   // room: the live truth of the session (host, recording, ended)
  var last = [], order = 'top', ul = $('list'), items = {};

  // Stop everything that belongs to the current session: poll, stream, pending list.
  function teardown() {
    clearTimeout(timer); timer = null;
    if (live) { live.close(); live = null; }
    clearInterval(wd); wd = null; clearTimeout(reopen); reopen = null; attempt = 0; wasDown = false;
    sseOpen = false; code = null; busy = false; seenV = null; room = null; gate = { kind: 'open', closed: false };
    if (typeof inviteCard !== 'undefined' && inviteCard) inviteCard.hidden = true;
    applyReactions(null); closeSheet(true);
    last = []; Object.keys(items).forEach(function (id) { items[id].li.remove(); delete items[id]; });
  }

  var joining = null;
  function join(c) {
    teardown();
    joining = c;
    setCode(c);
    say('Looking for it...');
    Api.find(c).then(function (f) {
      if (joining !== c) return null;
      API = f.origin;
      return api('GET', '/questions/session/' + c);
    }).then(function (r) {
      if (!r) return;
      if (joining !== c) return;
      if (r.status === 429) return showEnter('Too many tries. Wait a minute.', true);
      if (r.status === 404 && r.body && r.body.ended) return showEnter(AR.ENDED, true);
      if (r.status !== 200) return showEnter("We can't find that code. Check it and try again.", true);
      code = c;
      history.replaceState(null, '', '/ask/#' + c);
      try { voted = JSON.parse(store.get('gr.voted.' + c) || '{}'); } catch (e) { voted = {}; }
      $('enter').hidden = true; $('room').hidden = false; $('ask-form').hidden = false;
      body.classList.add('in-room');
      applyTitle(r.body.title);
      applyReactions(r.body.reactions);
      renderAsker();
      setClosed(!r.body.open);
      if (r.body.room) applyRoom(r.body.room);
      refresh(); schedule(); openStream();   // openStream does nothing while closed
    }).catch(function () { showEnter('No connection. Try again.', true); });
  }

  // Closed means the Mac is not in Stage right now (S12.2): the list is empty, nothing is streamed, and the page checks
  // again every 15 s so it opens by itself, with the new visit's empty list.
  function setClosed(closed) {
    var was = body.classList.contains('closed');
    $('closed').hidden = !closed;
    body.classList.toggle('closed', closed);
    applyInputs();
    if (closed && !was) {
      last = []; render();
      if (live) { live.close(); live = null; sseOpen = false; }
    }
    if (was && !closed) {          // a new visit: start clean, go live
      last = []; render(); voted = {}; saveVotes();
      openStream(); schedule();
    }
  }

  // ---- the room's live truth (live-truth.md C): questions and reactions open only while a take runs and the host is heard from.
  function applyInputs() {
    var shut = body.classList.contains('closed') || gate.closed;
    $('send').disabled = shut; $('text').disabled = shut;
  }
  function endedScreen() {
    if (demo) { clearTimeout(timer); }
    teardown(); joining = null;
    $('room').hidden = true; $('ask-form').hidden = true; $('enter').hidden = false;
    body.classList.remove('in-room', 'closed', 'gated');
    setCode(''); say(AR.ENDED);
    document.title = 'Ask a question';
  }
  function applyRoom(r) {
    if (!r || typeof r !== 'object') return;
    room = r;
    var g = AR.gate(r);
    if (g.kind === 'ended') return endedScreen();
    gate = g;
    $('closed').hidden = !body.classList.contains('closed') || g.kind === 'update';
    body.classList.toggle('gated', g.closed);
    body.classList.toggle('lost', g.kind === 'lost');
    $('gate').hidden = !g.closed;
    $('gate-title').textContent = g.title; $('gate-line').textContent = g.line;
    $('text').placeholder = g.closed ? g.line : 'Type your question for the speaker';
    applyInputs();
  }

  /* ---------- the session's name, live ---------- */
  function applyTitle(t) {
    t = (typeof t === 'string' && t.trim()) || 'Ask a question';
    if ($('title').textContent !== t) $('title').textContent = t;
    if (document.title !== t) document.title = t;
  }

  /* ---------- reactions: "How is it going?" (stage-mode.md S9). Five round buttons from the session, and + for any emoji ---------- */
  var COMMON = ['😀', '😂', '🤣', '😍', '🤩', '😎', '🥳', '🤯', '😮', '😬', '😅', '😢', '😭', '😡', '😴', '🤔', '🥹', '🤞',
    '👍', '👎', '👏', '🙌', '🙏', '💪', '👌', '🤝', '👀', '🔥', '❤️', '💔', '💯', '✨', '🎉', '💡', '✅', '❌', '❓', '❗', '🚀', '⭐'];
  // One emoji only: a flag, keycap, skin tone or joined sequence counts as one; the server checks the same way.
  var EMO = '\\p{Extended_Pictographic}(?:\\uFE0F|\\p{Emoji_Modifier})?';
  var EMOJI_RE = null;
  try { EMOJI_RE = new RegExp('^(?:\\p{Regional_Indicator}{2}|[0-9#*]\\uFE0F?\\u20E3|' + EMO + '(?:\\u200D' + EMO + ')*(?:[\\u{E0020}-\\u{E007E}]+\\u{E007F})?)$', 'u'); } catch (e) {}
  function oneEmoji(s) {
    s = (s || '').trim();
    if (!s) return null;
    if (window.Intl && Intl.Segmenter) { var n = 0, it = new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(s)[Symbol.iterator](); while (!it.next().done) n++; if (n !== 1) return null; }
    return !EMOJI_RE || EMOJI_RE.test(s) ? s : null;
  }
  var reactSet = null, reactOn = false, reactBtns = {}, plusBtn = null, reactMsgTimer = null, lastFocus = null;
  var calm = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : { matches: false };

  function reactSay(text) {
    var m = $('react-msg'); m.textContent = text || '';
    clearTimeout(reactMsgTimer);
    if (text) reactMsgTimer = setTimeout(function () { m.textContent = ''; }, 1400);
  }
  function applyReactions(cfg) {
    var on = !!(cfg && cfg.enabled && cfg.emoji && cfg.emoji.length);
    reactOn = on;
    $('react').hidden = !on;
    if (!on) { closeSheet(true); return; }
    var key = cfg.emoji.join('|');
    if (reactSet === key) return;
    reactSet = key;
    var row = $('react-row'); row.textContent = ''; reactBtns = {};
    cfg.emoji.forEach(function (e) {
      var b = document.createElement('button'); b.type = 'button'; b.className = 'rbtn';
      var s = document.createElement('span'); s.textContent = e; b.appendChild(s);
      b.setAttribute('aria-label', 'Send reaction ' + e);
      b.addEventListener('click', function () { sendReaction(e, b); });
      row.appendChild(b); reactBtns[e] = b;
    });
    plusBtn = document.createElement('button'); plusBtn.type = 'button'; plusBtn.className = 'rbtn';
    plusBtn.setAttribute('aria-label', 'More reactions'); plusBtn.setAttribute('aria-haspopup', 'dialog');
    plusBtn.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>';
    plusBtn.addEventListener('click', openSheet);
    row.appendChild(plusBtn);
  }

  function cool(btn, ms) {
    if (!btn) return;
    btn.classList.add('cool'); btn.setAttribute('aria-disabled', 'true'); btn.style.setProperty('--cool', ms + 'ms');
    setTimeout(function () { btn.classList.remove('cool'); btn.removeAttribute('aria-disabled'); }, ms);
  }
  // A short float-up of the emoji from the button (transform and opacity only). With reduced motion there is no float: the button dims
  // for its cooldown and the line under the row says "Sent".
  function fly(emoji, btn) {
    if (calm.matches || !btn) return;
    var box = $('react'), a = btn.getBoundingClientRect(), b = box.getBoundingClientRect();
    if (box.querySelectorAll('.fly').length > 10) return;
    var f = document.createElement('span'); f.className = 'fly'; f.setAttribute('aria-hidden', 'true'); f.textContent = emoji;
    f.style.setProperty('--x', Math.round(a.left - b.left + a.width / 2) + 'px');
    f.style.setProperty('--y', Math.round(a.top - b.top + a.height / 2) + 'px');
    f.style.setProperty('--dx', Math.round((Math.random() - .5) * 56) + 'px');
    box.appendChild(f);
    var gone = function () { if (f.parentNode) f.parentNode.removeChild(f); };
    f.addEventListener('animationend', gone); setTimeout(gone, 1400);
  }
  function sendReaction(emoji, btn) {
    if (!code || !reactOn || gate.closed || (btn && btn.classList.contains('cool'))) return;
    cool(btn, 900);
    fly(emoji, btn);
    reactSay('Sent ' + emoji);
    if (demo) return; // The review state never sends a reaction to a live room.
    var asked = code;
    api('POST', '/questions/' + asked + '/react', { emoji: emoji, device: DEVICE }).then(function (r) {
      if (code !== asked) return;
      if (r.status === 404 && r.body && r.body.ended) { endedScreen(); return; }
      if (r.status === 409 && AR.roomFromRefusal(r.body)) { applyRoom(AR.roomFromRefusal(r.body)); reactSay(''); return; }
      if (r.status === 409) { if (r.body && r.body.error === 'Reactions are off.') applyReactions(null); else refresh(); return; }
      if (r.status === 429) { cool(btn, 1500); reactSay('Easy now, a moment.'); return; }
      if (r.status === 400 && r.body && r.body.error === 'Pick one emoji.') { reactSay('That is not an emoji.'); return; }
      if (r.status === 404) { refresh(); return; }
      if (r.status !== 200) reactSay('Could not send. Try again.');
    }).catch(function () { reactSay('Could not send. Check your connection.'); });
  }

  /* the + sheet: a grid of common emoji, and a field for any emoji */
  function buildGrid() {
    var g = $('react-grid'); if (g.firstChild) return;
    COMMON.forEach(function (e) {
      var b = document.createElement('button'); b.type = 'button'; b.textContent = e; b.setAttribute('aria-label', e);
      b.addEventListener('click', function () { var to = plusBtn; closeSheet(); sendReaction(e, to); });
      g.appendChild(b);
    });
  }
  function openSheet() {
    if (!reactOn) return;
    buildGrid();
    lastFocus = document.activeElement;
    $('react-custom').value = ''; $('react-custom-err').textContent = '';
    $('react-sheet').hidden = false;
    $('react-sheet-card').focus();
  }
  function closeSheet(quiet) {
    if ($('react-sheet').hidden) return;
    $('react-sheet').hidden = true;
    if (!quiet && lastFocus && lastFocus.focus) lastFocus.focus();
  }
  $('react-close').addEventListener('click', function () { closeSheet(); });
  $('react-sheet').addEventListener('click', function (e) { if (e.target === $('react-sheet')) closeSheet(); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !$('react-sheet').hidden) closeSheet(); });
  $('react-custom-form').addEventListener('submit', function (e) {
    e.preventDefault();
    var em = oneEmoji($('react-custom').value);
    if (!em) { $('react-custom-err').textContent = 'Type one emoji, nothing else.'; return; }
    var to = plusBtn; closeSheet(); sendReaction(em, to);
  });
  $('react-custom').addEventListener('input', function () { $('react-custom-err').textContent = ''; });

  function setOffline(off) { $('offline').hidden = !off; }
  window.addEventListener('offline', function () { setOffline(true); });
  window.addEventListener('online', function () { refresh(); });

  function schedule() {
    clearTimeout(timer); timer = null;
    // Closed: look again every 15 s. Open: polling is the fallback, quick when the live stream is down, a slow safety net (2 min) when it is up.
    var wait = body.classList.contains('closed') ? 15000 : sseOpen ? 120000 : 4000;
    if (demo) wait = 3600000;
    timer = setTimeout(function () { refresh(); schedule(); }, wait);
  }

  function openStream() {
    if (!window.EventSource || live || body.classList.contains('closed')) return;
    clearTimeout(reopen); reopen = null;
    lastEvt = Date.now();
    if (!wd) wd = setInterval(watchdog, 5000);
    live = new EventSource(API + '/api/questions/session/' + code + '/stream');
    var mine = live;
    var heard = function () { if (live === mine) lastEvt = Date.now(); };
    live.onopen = function () {
      if (live !== mine) return;
      sseOpen = true; lastEvt = Date.now(); attempt = 0;
      // Back after a gap: say so is over, and read the list once (the values arrive with the stream's first frames).
      if (wasDown) { wasDown = false; setOffline(false); refresh(); }
    };
    live.addEventListener('ping', heard);
    live.addEventListener('room', function (ev) {
      if (live !== mine) return;
      heard();
      try { applyRoom(JSON.parse(ev.data)); } catch (e) {}
    });
    // A live value comes WITH its value: apply it, fetch nothing (session-ledger.md L7).
    live.addEventListener('live', function (ev) {
      if (live !== mine) return;
      heard();
      var d = null; try { d = JSON.parse(ev.data); } catch (e) { return; }
      if (d && d.key) applyLive(d.key, d.value);
    });
    live.addEventListener('change', function (ev) {
      if (live !== mine) return;
      heard();
      // The event carries the session's version. A page that already holds it has nothing new to read.
      var v = null, d = {}; try { d = JSON.parse(ev.data) || {}; v = d.v; } catch (e) {}
      // The reactions and the session's name ride on the event, and apply at once (they do not move the list's version).
      if (d.reactions) applyReactions(d.reactions);
      if (d.room) applyRoom(d.room);
      if (typeof d.title === 'string') applyTitle(d.title);
      if (typeof v === 'number' && v === seenV) return;
      refresh();
    });
    live.onerror = function () {
      if (live !== mine) return;
      sseOpen = false;
      // The browser retries by itself while it can; once it gives up (CLOSED) we open it again ourselves, with backoff.
      if (live.readyState === 2) restartStream();
    };
  }
  // Dead or closed: show "Reconnecting\u2026" and open it again after a pause that grows (1 s to 15 s).
  function restartStream() {
    if (live) { live.onerror = null; live.close(); live = null; }
    sseOpen = false; wasDown = true; setOffline(true);
    clearTimeout(reopen);
    reopen = setTimeout(function () { reopen = null; openStream(); }, G.backoff(attempt++, Math.random()));
  }
  function watchdog() {
    if (!live || body.classList.contains('closed')) return;
    if (G.streamStale(lastEvt, Date.now(), AR.STALE_MS)) restartStream();   // 12 s of silence: the server pings every 5 s, so this one is dead
  }
  window.addEventListener('online', function () { if (live && G.streamStale(lastEvt, Date.now(), AR.STALE_MS)) restartStream(); });
  document.addEventListener('visibilitychange', function () { if (!document.hidden && live && G.streamStale(lastEvt, Date.now(), AR.STALE_MS)) restartStream(); });

  // What the server pushed as a live value: the question on screen (with its words), the session's name. Others are not shown on this page.
  function applyLive(key, v) {
    if (!v) return;
    if (key === 'title' && typeof v.title === 'string') applyTitle(v.title);
    else if (key === 'question') {
      var r = G.liveShown(last, v);
      last = r.list; render();
      if (!r.known) refresh();   // a question this page has not read yet: read the list once
    }
  }

  function refresh() {
    if (!code || busy) return;
    busy = true;
    var asked = code;
    if (demo) { busy = false; return; }
    api('GET', '/questions/session/' + asked + '/public?deviceId=' + encodeURIComponent(DEVICE)).then(function (r) {
      if (code !== asked) return; // left or switched meanwhile
      busy = false;
      if (r.status === 404) {
        // Gone for good: stop polling and close the stream, say so once, no focus change.
        endedScreen();
        return;
      }
      if (r.status !== 200) return setOffline(true);   // includes 429: the page keeps what it has and tries again on its next poll
      setOffline(false);
      setClosed(!r.body.open);
      if (r.body.room) applyRoom(r.body.room);
      if (typeof r.body.title === 'string') applyTitle(r.body.title);
      applyReactions(r.body.reactions);
      everyone = r.body.everyoneSees === true;
      if (typeof r.body.v === 'number') seenV = r.body.v;
      last = r.body.questions || [];
      render();
    }).catch(function () { if (code === asked) { busy = false; setOffline(true); } });
  }

  function sorted() {
    var qs = last.slice();
    if (order === 'new' || !everyone) qs.sort(function (a, b) { return a.created < b.created ? 1 : a.created > b.created ? -1 : 0; });
    // What the speaker has on screen stays on top in either order.
    return qs.filter(function (q) { return q.status === 'shown'; }).concat(qs.filter(function (q) { return q.status !== 'shown'; }));
  }

  function build(q) {
    var li = document.createElement('li');
    var bodyEl = document.createElement('div'); bodyEl.className = 'body';
    var p = document.createElement('p'); p.className = 'q';
    var who = document.createElement('p'); who.className = 'who';
    var tag = document.createElement('span'); tag.className = 'tag';
    var reply = document.createElement('p'); reply.className = 'reply';
    bodyEl.appendChild(p); bodyEl.appendChild(who); bodyEl.appendChild(tag); bodyEl.appendChild(reply);
    var btn = document.createElement('button'); btn.type = 'button'; btn.className = 'vote';
    var svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    svg.setAttribute('viewBox', '0 0 24 24'); svg.setAttribute('aria-hidden', 'true');
    var path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', 'M6 15l6-6 6 6');
    svg.appendChild(path);
    var n = document.createElement('span'); n.className = 'n';
    btn.appendChild(svg); btn.appendChild(n);
    btn.addEventListener('click', function () { vote(q.id); });
    li.appendChild(bodyEl); li.appendChild(btn);
    return { li: li, p: p, who: who, tag: tag, reply: reply, btn: btn, n: n };
  }
  function setText(el, t) { if (el.textContent !== t) el.textContent = t; }

  function render() {
    var qs = sorted(), closed = body.classList.contains('closed');
    var L = G.layoutFor(everyone);
    setText($('listtitle'), L.heading); $('seg').hidden = !L.showOrder;
    if ($('empty').getAttribute('data-for') !== L.heading) {   // line breaks as <br>, built with nodes, never as HTML
      var em = $('empty'); em.textContent = ''; em.setAttribute('data-for', L.heading);
      L.empty.split('\n').forEach(function (line, i) { if (i) em.appendChild(document.createElement('br')); em.appendChild(document.createTextNode(line)); });
    }
    $('empty').hidden = qs.length > 0 || closed;
    // Keep what the reader is looking at where it is while the list changes under them.
    var anchor = null, before = 0;
    if (window.scrollY > 40) {
      var lis = ul.children, top = 0;
      for (var i = 0; i < lis.length; i++) {
        var r = lis[i].getBoundingClientRect();
        if (r.bottom > top + 8) { anchor = lis[i]; before = r.top; break; }
      }
    }
    var seen = {};
    var ref = ul.firstChild;
    qs.forEach(function (q) {
      seen[q.id] = 1;
      var it = items[q.id] || (items[q.id] = build(q));
      setText(it.p, q.text);
      setText(it.who, q.name || ''); it.who.hidden = !q.name;
      var st = q.status === 'shown' ? 'On screen now' : q.status === 'answered' ? 'Answered' : '';
      setText(it.tag, st); it.tag.hidden = !st;
      it.li.className = q.status === 'answered' || q.status === 'shown' ? q.status : '';
      var mine = !!voted[q.id];
      setText(it.n, String(q.votes));
      it.btn.setAttribute('aria-pressed', mine ? 'true' : 'false');
      // Tapping a vote you gave takes it back. While questions are private nobody votes, so the button goes.
      it.btn.disabled = closed;
      it.btn.hidden = !G.layoutFor(everyone).showVotes;
      it.btn.setAttribute('aria-label', (mine ? 'You voted for this question. Tap to take your vote back. ' : 'Vote for this question. ') + q.votes + (q.votes === 1 ? ' vote' : ' votes'));
      // A private reply, only ever sent to the person who asked.
      setText(it.reply, q.reply ? 'Reply: ' + q.reply : ''); it.reply.hidden = !q.reply;
      if (it.li === ref) ref = ref.nextSibling; else ul.insertBefore(it.li, ref);
    });
    Object.keys(items).forEach(function (id) {
      if (!seen[id]) { items[id].li.remove(); delete items[id]; }
    });
    if (anchor && anchor.isConnected) {
      var d = anchor.getBoundingClientRect().top - before;
      if (Math.abs(d) > 1) window.scrollBy(0, d);
    }
  }

  /* ---------- invite a neighbour: the code large and the room's own join link as a QR ---------- */
  var inviteCard = $('invite-card'), inviteBtn = $('invite'), inviteFrom = null;
  function loadEncoder() {
    if (window.GRQR) return Promise.resolve();
    return new Promise(function (res, rej) {
      var s = document.createElement('script'); s.src = '/ask/qrencode.js' + ASSET;
      s.onload = res; s.onerror = rej; document.head.appendChild(s);
    });
  }
  function openInvite() {
    if (!code) return;
    inviteFrom = document.activeElement;
    $('invite-code').textContent = G.group(code);
    inviteCard.hidden = false; $('invite-close').focus();
    loadEncoder().then(function () {
      var p = window.GRQR.svgPath(window.GRQR.encode(G.joinLink(code, Api.SITE)), 2), svg = $('invite-qr');
      svg.setAttribute('viewBox', '0 0 ' + p.size + ' ' + p.size);
      svg.firstChild.setAttribute('d', p.d);
    }).catch(function () { $('invite-qr').hidden = true; });
  }
  function closeInvite() { inviteCard.hidden = true; if (inviteFrom && inviteFrom.focus) inviteFrom.focus(); }
  inviteBtn.addEventListener('click', openInvite);
  inviteCard.addEventListener('click', closeInvite);
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !inviteCard.hidden) closeInvite(); });

  function setOrder(o) {
    order = o;
    $('o-top').setAttribute('aria-pressed', String(o === 'top'));
    $('o-new').setAttribute('aria-pressed', String(o === 'new'));
    render();
  }
  $('o-top').addEventListener('click', function () { setOrder('top'); });
  $('o-new').addEventListener('click', function () { setOrder('new'); });

  function saveVotes() { store.set('gr.voted.' + code, JSON.stringify(voted)); }
  function vote(id) {
    var had = !!voted[id];
    if (had) delete voted[id]; else voted[id] = 1;
    saveVotes();
    last.forEach(function (q) { if (q.id === id) q.votes = Math.max(0, q.votes + (had ? -1 : 1)); });
    render();
    function undo() { if (had) voted[id] = 1; else delete voted[id]; saveVotes(); }
    api('POST', '/questions/question/' + id + (had ? '/unvote' : '/vote'), { deviceId: DEVICE }).then(function (r) {
      if (r.status >= 400) undo();
      refresh();
    }).catch(function () { undo(); refresh(); });
  }

  /* ---------- ask ---------- */
  var text = $('text'), sendTimer = null;
  function grow() {
    text.style.height = 'auto';
    text.style.height = Math.min(text.scrollHeight + 2, window.innerHeight * 0.4) + 'px';
  }
  text.addEventListener('input', function () {
    var left = 280 - text.value.length;
    $('left').textContent = String(left);
    $('left').parentNode.classList.toggle('low', left <= 20);
    $('ask-msg').textContent = ''; $('ask-msg').classList.remove('err');
    grow();
  });
  function askMsg(t, bad) { $('ask-msg').textContent = t; $('ask-msg').classList.toggle('err', !!bad); }
  $('ask-form').addEventListener('submit', function (e) {
    e.preventDefault();
    var q = text.value.trim(), name = savedName();
    if (!q) { askMsg('Write a question first.', true); text.focus(); return; }
    var send = $('send'); send.disabled = true; send.textContent = 'Sending';
    api('POST', '/questions/session/' + code + '/question', { text: q, name: name, deviceId: DEVICE }).then(function (r) {
      var closed = body.classList.contains('closed');
      if (r.status === 201) {
        text.value = ''; $('left').textContent = '280'; $('left').parentNode.classList.remove('low'); grow();
        askMsg('Thank you. The speaker can see it.');
        send.textContent = 'Sent';
        clearTimeout(sendTimer);
        sendTimer = setTimeout(function () { send.textContent = 'Send'; askMsg(''); }, 2500);
        send.disabled = closed || gate.closed;
        refresh();
      } else if (r.status === 404 && r.body && r.body.ended) {
        endedScreen();
      } else if (r.status === 409 && AR.roomFromRefusal(r.body)) {
        send.textContent = 'Send'; applyRoom(AR.roomFromRefusal(r.body)); askMsg('');   // the typed words stay
      } else {
        send.textContent = 'Send'; send.disabled = closed || gate.closed;
        askMsg((r.body && r.body.error) || 'That did not send. Try again.', true);
      }
    }).catch(function () { send.textContent = 'Send'; send.disabled = false; askMsg('No connection. Try again.', true); });
  });

  /* ---------- scan a QR code ---------- */
  var sheet = $('sheet'), cam = $('cam'), stream = null, scanning = false, detector = null, canvas = null, opener = null, errTimer = null;
  var hasCam = !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia) && window.isSecureContext !== false;
  $('scan-wrap').hidden = !hasCam;

  function scanSay(t, bad) { var m = $('scan-msg'); m.textContent = t; m.classList.toggle('err', !!bad); }
  var IDLE = 'Point the camera at the QR code on the screen.';

  function loadJsQR() {
    if (window.jsQR) return Promise.resolve();
    return new Promise(function (res, rej) {
      var s = document.createElement('script'); s.src = '/ask/vendor/jsqr.js' + ASSET;
      s.onload = res; s.onerror = rej; document.head.appendChild(s);
    });
  }

  function openScanner() {
    opener = document.activeElement;
    scanSay('Starting the camera...');
    sheet.hidden = false; $('scan-cancel').focus();
    var want = { video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 } }, audio: false };
    navigator.mediaDevices.getUserMedia(want).catch(function (e) {
      if (e && e.name === 'OverconstrainedError') return navigator.mediaDevices.getUserMedia({ video: true, audio: false });
      throw e;
    }).then(function (s) {
      if (sheet.hidden) { s.getTracks().forEach(function (t) { t.stop(); }); return; }
      stream = s; cam.srcObject = s;
      return cam.play().then(function () { return startDecoding(); });
    }).catch(function (e) {
      var n = e && e.name;
      if (sheet.hidden) return;
      if (n === 'NotAllowedError' || n === 'SecurityError') scanSay('The camera is blocked. Allow it in your browser settings, or type the code.', true);
      else if (n === 'NotFoundError' || n === 'DevicesNotFoundError') scanSay('No camera found. Type the code instead.', true);
      else scanSay('The camera would not start. Type the code instead.', true);
    });
  }

  function startDecoding() {
    var ready;
    if ('BarcodeDetector' in window) {
      try { detector = new window.BarcodeDetector({ formats: ['qr_code'] }); } catch (e) { detector = null; }
    }
    ready = detector ? Promise.resolve() : loadJsQR();
    return ready.then(function () { scanSay(IDLE); scanning = true; tick(); }).catch(function () {
      scanSay('The scanner could not load. Type the code instead.', true);
    });
  }

  function decode() {
    if (detector) {
      return detector.detect(cam).then(function (r) { return r && r[0] ? r[0].rawValue : null; }).catch(function () { return null; });
    }
    var w = cam.videoWidth, h = cam.videoHeight;
    if (!w || !h) return Promise.resolve(null);
    var k = Math.min(1, 640 / Math.max(w, h));
    canvas = canvas || document.createElement('canvas');
    canvas.width = Math.round(w * k); canvas.height = Math.round(h * k);
    var ctx = canvas.getContext('2d', { willReadFrequently: true });
    ctx.drawImage(cam, 0, 0, canvas.width, canvas.height);
    var img = ctx.getImageData(0, 0, canvas.width, canvas.height);
    var hit = window.jsQR(img.data, img.width, img.height, { inversionAttempts: 'dontInvert' });
    return Promise.resolve(hit ? hit.data : null);
  }

  function tick() {
    if (!scanning) return;
    decode().then(function (raw) {
      if (!scanning) return;
      if (raw) {
        var c = G.parseQr(raw, [location.host].concat(APP_HOSTS));
        if (c) { closeScanner(); join(c); return; }
        scanSay("That isn't a Greenroom code.", true);
        clearTimeout(errTimer); errTimer = setTimeout(function () { if (scanning) scanSay(IDLE); }, 2500);
      }
      setTimeout(tick, 120);
    });
  }

  function closeScanner() {
    scanning = false; detector = null;
    clearTimeout(errTimer);
    if (stream) { stream.getTracks().forEach(function (t) { t.stop(); }); stream = null; }
    cam.srcObject = null;
    sheet.hidden = true;
    if (opener && opener.focus) opener.focus();
  }
  $('scan').addEventListener('click', openScanner);
  $('scan-cancel').addEventListener('click', closeScanner);
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !sheet.hidden) closeScanner(); });
  document.addEventListener('visibilitychange', function () { if (document.hidden && !sheet.hidden) closeScanner(); });
  window.addEventListener('pagehide', function () { if (!sheet.hidden) closeScanner(); });

  track();
  // #demo=open|before|between|lost|ended draws the room in that state with no network (for looking at the page; never runs for a real code).
  var dm = /^#demo=(\w+)$/.exec(location.hash);
  if (dm && AR.DEMOS[dm[1]]) {
    demo = true; code = '000000';
    $('enter').hidden = true; $('room').hidden = false; $('ask-form').hidden = false; body.classList.add('in-room');
    applyTitle('Q&A with the product team'); renderAsker();
    last = [
      { id: '1', text: 'Will the recording be shared afterwards?', name: 'Mira', votes: 3, status: 'new', created: new Date(Date.now() - 60000).toISOString(), mine: true },
      { id: '2', text: 'How long is the delay on the audience screen?', name: '', votes: 1, status: 'shown', created: new Date(Date.now() - 120000).toISOString(), mine: false },
    ];
    everyone = true; render();
    applyReactions({ enabled: true, emoji: ['❤️', '👍', '👏', '😂', '🤔'] });
    applyRoom(AR.DEMOS[dm[1]]);
    return;
  }
  var start = codeFromUrl();
  if (start.length === 6) join(start); else showEnter();
  }
})();
