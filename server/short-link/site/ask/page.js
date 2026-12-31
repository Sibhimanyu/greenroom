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
  var wasUp = false;
  var kbState = null;   // Rooms only (AskRules.keyboard)
  function seenHeight() { var v = window.visualViewport; return v ? v.height * (v.scale || 1) : window.innerHeight; }
  function track() {
    var v = window.visualViewport;
    if (roomy) return trackRoom();
    var kb = v ? Math.max(0, window.innerHeight - v.height - v.offsetTop) : 0;
    root.style.setProperty('--kb', Math.round(kb) + 'px');
    var up = kb > 80;
    if (body.classList.toggle('kb', up) !== wasUp) { wasUp = up; grow(); }
  }
  function trackRoom() {
    var a = document.activeElement, seen = seenHeight();
    var typing = !!a && (a.tagName === 'TEXTAREA' || (a.tagName === 'INPUT' && a.type !== 'hidden'));
    kbState = AR.keyboard(kbState, { inner: window.innerHeight, seen: seen, width: window.innerWidth, typing: typing });
    var up = kbState.up;
    root.style.setProperty('--kb', (up ? Math.max(0, Math.round(window.innerHeight - seen)) : 0) + 'px');
    body.classList.toggle('kb', up);
    if (up && a === $('text')) closeSheet(true);
    fit(); grow();
    if (up) reveal();
  }
  // With the keyboard up: the card's foot (name, Send) sits right above it; what does not fit scrolls away from the top.
  function reveal() {
    var form = $('ask-form'), v = window.visualViewport;
    if (!v || !form.contains(document.activeElement)) return;
    var r = form.getBoundingClientRect(), over = r.bottom - (v.offsetTop + v.height - 8);
    if (over > 1) window.scrollBy(0, over);
    else if (r.top < v.offsetTop - 1) window.scrollBy(0, Math.max(over, r.top - v.offsetTop - 8));
  }
  window.addEventListener('resize', function () { if (roomy) track(); });
  if (window.visualViewport) {
    window.visualViewport.addEventListener('resize', track);
    window.visualViewport.addEventListener('scroll', track);
  }
  /* ---------- the name: asked with the code, shown in the ask box (owner, 2026-12-15) ---------- */
  function savedName() { return (store.get('gr.name') || '').trim(); }
  function renderAsker() {
    var n = savedName();
    if (roomy && document.activeElement !== $('name2')) $('name2').value = n;
    $('nameEdit').textContent = n || 'No name';
    $('nameEdit').setAttribute('aria-label', n ? 'Asking as ' + n + '. Change your name' : 'Asking without a name. Add your name');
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
  $('name2').addEventListener('input', function () { if (roomy) { store.set('gr.name', $('name2').value.trim()); $('name').value = savedName(); } });
  $('nameDone').addEventListener('click', nameDone);
  $('name2').addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); if (roomy) $('name2').blur(); else nameDone(); } });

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
  var room = null, gate = { kind: 'open', closed: false }, rgate = gate, asks = null, demo = false, words = AR.words(false);   // gate: the question box; rgate: reactions. room: the live truth of the session (host, recording, ended)
  var last = [], order = 'top', ul = $('list'), items = {};

  // Stop everything that belongs to the current session: poll, stream, pending list.
  function teardown() {
    clearTimeout(timer); timer = null;
    if (live) { live.close(); live = null; }
    clearInterval(wd); wd = null; clearTimeout(reopen); reopen = null; attempt = 0; wasDown = false;
    sseOpen = false; code = null; busy = false; seenV = null; room = null; gate = rgate = { kind: 'open', closed: false }; asks = null;
    body.classList.remove('gated', 'quiet', 'lost', 'noreact', 'off'); $('gate').hidden = true; sayAs(false); art('enter-pic', false);
    if (typeof inviteCard !== 'undefined' && inviteCard) inviteCard.hidden = true;
    applyReactions(null); closeSheet(true);
    last = []; sent = {}; Object.keys(items).forEach(function (id) { items[id].li.remove(); delete items[id]; });
    listed = false;
    endRest();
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
      if (r.status === 404 && r.body && r.body.ended) { showEnter(r.body.room ? AR.CODE_ENDED : AR.ENDED, true); return art('enter-pic', r.body.room); }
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
      applyAsks(r.body);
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
      last = []; sent = {}; render();
      if (live) { live.close(); live = null; sseOpen = false; }
    }
    if (was && !closed) {          // a new visit: start clean, go live
      last = []; render(); voted = {}; saveVotes();
      openStream(); schedule();
    }
  }

  // ---- the room's live truth (live-truth.md C): questions and reactions open only while a take runs and the host is heard from.
  // A room that says `anytime` takes questions whether or not a take runs, and shuts them only with its Questions off.
  function applyInputs() {
    var shut = body.classList.contains('closed') || gate.closed;
    $('send').disabled = shut; $('text').disabled = shut;
  }
  function endedScreen() {
    if (demo) { clearTimeout(timer); }
    var over = words.ended, wasRoom = roomy;   // said as the room or session it was; teardown forgets which
    teardown(); joining = null;
    $('room').hidden = true; $('ask-form').hidden = true; $('enter').hidden = false;
    body.classList.remove('in-room', 'closed', 'gated');
    setCode(''); say(over); art('enter-pic', wasRoom);
    document.title = 'Ask a question';
  }
  function applyRoom(r) {
    if (!r || typeof r !== 'object') return;
    room = r;
    if (AR.gate(r).kind === 'ended') return endedScreen();
    applyGate();
  }
  // A Greenroom Rooms room (the service's `anytime`) says room and host; a session keeps the words the page came with.
  // Pictures are for a Greenroom Rooms room on its own page: an everyday session never loads one, nor does the page
  // while /room/ frames it (that screen has its own).
  var roomy = false;
  function art(id, on) {
    var p = $(id); if (!p) return;
    on = !!on && window === window.parent;
    if (on && !p.getAttribute('src')) p.setAttribute('src', p.getAttribute('data-src'));
    p.hidden = !on;
  }
  function sayAs(isRoom) {
    words = AR.words(isRoom); roomy = !!isRoom;
    dress(roomy);
    var q = function (s) { return document.querySelector(s); };
    var closed = q('#closed .wtitle'), line = q('#closed .wbody');
    if (closed) closed.textContent = words.waiting;
    if (line) line.textContent = words.waitingLine;
    placeholder();
    $('invite').setAttribute('aria-label', words.inviteLabel);
    $('invite-qr').setAttribute('aria-label', words.qrLabel);
  }
  function applyAsks(b) {
    if (b && b.anytime === true) sayAs(true);
    var next = b && b.anytime === true ? { anytime: true, off: b.questionsOff === true } : null;
    if (!next && !asks) return;
    asks = next; applyGate();
  }
  function applyGate() {
    var g = AR.questionGate(room, asks);
    gate = g; rgate = AR.reactionGate(room, asks);
    $('closed').hidden = !body.classList.contains('closed') || g.kind === 'update';
    body.classList.toggle('gated', g.closed);
    body.classList.toggle('quiet', rgate.closed);
    // A room shows no faded row: what shuts it (Questions off) is said by the gate, and the row goes.
    var gone = !!(asks && asks.anytime) && rgate.closed;
    body.classList.toggle('noreact', gone);
    if (gone) closeSheet(true);
    // Questions off (a room): no box, name or Send that would not work. The typed words stay in the hidden box and come back with it.
    var off = g.kind === 'off';
    if (off && !body.classList.contains('off')) askMsg('');
    body.classList.toggle('off', off);
    body.classList.toggle('lost', g.kind === 'lost');
    $('gate').hidden = !g.title;
    $('gate-title').textContent = g.title; $('gate-line').textContent = g.line;
    placeholder();   // why it is shut is said once, above
    applyInputs();
    fit();
  }

  /* ---------- the Rooms look (day 30): body.rooms. An everyday session never gets it. ---------- */
  var dressed = false, big = false, fitted = false, listed = false;
  var released = false;   // just sent: the box may keep the caret, but nobody is writing in it
  var framed = window !== window.parent;
  function media(q) { return window.matchMedia ? window.matchMedia(q) : { matches: false }; }
  var narrow = media('(max-width: 899px), (max-height: 500px)'), coarse = media('(pointer: coarse)');   // as in ask.css
  // Framed by /room/ on a computer the panel is narrow too, but that is not a phone.
  function phone() { return narrow.matches && (!framed || coarse.matches); }
  function placeholder() { $('text').placeholder = big && G.layoutFor(everyone).showVotes ? words.first : words.placeholder; }
  function dress(on) {
    if (on === dressed) return;
    dressed = on;
    var cols = document.querySelector('.question-columns'), list = cols.querySelector('.question-list');
    var label = document.querySelector('label[for=text]'), meta = document.querySelector('meta[name=theme-color]');
    var title = $('title'), gateEl = $('gate'), empty = $('empty');
    body.classList.toggle('rooms', on);
    body.classList.toggle('framed', on && framed);   // /room/'s panel has its own heading
    label.textContent = on ? 'Ask a question' : 'Ask a question\u2026';
    if (meta) meta.setAttribute('content', on ? '#F3F2EC' : '#FAFAF7');
    if (on) {
      cols.insertBefore(gateEl, cols.firstChild); cols.insertBefore(title, gateEl); list.appendChild(empty);
      $('namerow').hidden = false; $('name2').value = savedName();
      // The tallest height, noted before any keyboard: Android shrinks the page itself.
      kbState = AR.keyboard(null, { inner: window.innerHeight, seen: seenHeight(), width: window.innerWidth, typing: false });
    } else {
      document.querySelector('.gj-bar').insertBefore(title, $('invite'));
      $('room').insertBefore(gateEl, $('offline')); cols.insertBefore(empty, $('react'));
      $('namerow').hidden = true;
      big = fitted = false; kbState = null;
      body.classList.remove('big', 'tight', 'noq', 'kb');
      $('ask-form').style.height = $('ask-form').style.minHeight = '';
      root.style.removeProperty('--bar');
    }
  }
  // The ask card's size: big on a phone with no questions, and what the keyboard leaves.
  function fit() {
    if (!roomy) return;
    var form = $('ask-form'), a = document.activeElement, up = !!(kbState && kbState.up);
    body.classList.toggle('tight', phone());
    body.classList.toggle('noq', !ul.children.length);
    var next = AR.askCard({ big: big, phone: phone(), listed: listed, count: ul.children.length,
      open: !body.classList.contains('closed') && !gate.closed,
      writing: !!$('text').value || (!released && (a === $('text') || a === $('name2'))) });
    var change = next !== big, ease = change && fitted && canMove && !calm.matches && !form.hidden;
    var from = ease ? form.offsetHeight : 0;
    if (listed) fitted = true;
    big = next;
    body.classList.toggle('big', big);
    var bar = !up && narrow.matches && !$('react').hidden && !body.classList.contains('noreact') ? $('react').offsetHeight : 0;
    root.style.setProperty('--bar', bar + 'px');
    if (change) { placeholder(); grow(); }
    form.style.height = form.style.minHeight = '';
    if (big) {
      var top = form.getBoundingClientRect().top + window.scrollY, seen = seenHeight(), cap = AR.bigCap(window.innerWidth);
      if (up) {
        // No room under the title: it scrolls away and the card takes all that is seen.
        var h = seen - top - 8;
        if (h < 230) h = seen - 16;
        form.style.height = form.style.minHeight = Math.round(Math.min(cap, h)) + 'px';
      } else form.style.minHeight = Math.floor(Math.max(0, Math.min(cap, window.innerHeight - top - bar - 16))) + 'px';
    }
    if (ease) {
      var to = form.offsetHeight;
      form.animate([{ height: from + 'px', minHeight: from + 'px' }, { height: to + 'px', minHeight: to + 'px' }], { duration: 300, easing: 'ease-in-out' });
    }
  }
  // Left empty: with a keyboard up, wait for it to go (track() comes then).
  $('ask-form').addEventListener('focusin', function (e) { if (e.target === $('text') || e.target === $('name2')) released = false; });
  $('ask-form').addEventListener('focusout', function () { setTimeout(function () { if (!(kbState && kbState.up)) fit(); }, 0); });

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
  var reactSet = null, reactOn = false, plusBtn = null, reactMsgTimer = null, lastFocus = null;
  var calm = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : { matches: false };

  // Spoken once by a screen reader; seen only when there is something to see (not sent, or no motion).
  function reactSay(text, seen) {
    var m = $('react-msg'); m.textContent = text || '';
    m.classList.toggle('sr', !seen);
    clearTimeout(reactMsgTimer);
    if (text) reactMsgTimer = setTimeout(function () { m.textContent = ''; }, seen ? 3000 : 1600);
  }
  function applyReactions(cfg) {
    var on = !!(cfg && cfg.enabled && cfg.emoji && cfg.emoji.length);
    reactOn = on;
    $('react').hidden = !on;
    if (!on) { closeSheet(true); fit(); return; }
    var key = cfg.emoji.join('|');
    if (reactSet === key) return;
    reactSet = key;
    endRest();
    var row = $('react-row'); row.textContent = '';
    cfg.emoji.forEach(function (e) {
      var b = document.createElement('button'); b.type = 'button'; b.className = 'rbtn';
      var s = document.createElement('span'); s.textContent = e; b.appendChild(s);
      b.setAttribute('aria-label', 'Send reaction ' + e);
      b.addEventListener('click', function () { sendReaction(e, b); });
      row.appendChild(b);
    });
    plusBtn = document.createElement('button'); plusBtn.type = 'button'; plusBtn.className = 'rbtn';
    plusBtn.setAttribute('aria-label', 'More reactions'); plusBtn.setAttribute('aria-haspopup', 'dialog');
    plusBtn.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>';
    plusBtn.addEventListener('click', openSheet);
    row.appendChild(plusBtn);
    fit();
  }

  /* ---- one reaction at a time (day 29). The emoji lifts out of its button and leaves upwards, and until it is gone the whole
     row rests, + too, with a ring filling round the pressed button. The service holds nearly the same rule (reactions.js). ---- */
  var FLIGHT_MS = 1600, FALL_MS = 420;
  var rest = null;   // {btn, ring, fly, motion, timer, until, lifted}
  var canMove = !!document.documentElement.animate;
  function rowButtons() { return Array.prototype.slice.call($('react-row').children); }
  function ringOn(btn, ms) {
    var ns = 'http://www.w3.org/2000/svg', svg = document.createElementNS(ns, 'svg'), c = document.createElementNS(ns, 'circle');
    svg.setAttribute('class', 'ring'); svg.setAttribute('viewBox', '0 0 56 56'); svg.setAttribute('aria-hidden', 'true');
    c.setAttribute('cx', '28'); c.setAttribute('cy', '28'); c.setAttribute('r', '26.5'); c.setAttribute('pathLength', '100');
    svg.appendChild(c); btn.appendChild(svg);
    // Told as progress, not as decoration, so it fills with reduced motion too.
    if (canMove) c.animate([{ strokeDashoffset: 105 }, { strokeDashoffset: 0 }], { duration: ms, fill: 'forwards' });
    return svg;
  }
  // The way out of the button, as keyframes of transform and opacity: up past the middle of the screen in a soft S, growing to 1.6 times.
  function flightFrames(from) {
    var w = root.clientWidth, h = window.innerHeight, frames = [], N = 32;
    var endY = Math.min(h * .34, from.y - 200), endX = from.x + (w / 2 - from.x) * .6;
    var sway = Math.min(32, w * .08) * (from.x > w / 2 ? -1 : 1);
    for (var i = 0; i <= N; i++) {
      var t = i / N;
      var up = (1 - Math.cos(Math.PI * Math.pow(t, .85))) / 2;               // leaves gently, arrives gently
      var x = from.x + (endX - from.x) * up + sway * Math.sin(2 * Math.PI * up);
      var y = from.y + (Math.max(56, endY) - from.y) * up;
      var grow = Math.min(1, t / .42); grow = 1 - Math.pow(1 - grow, 3);
      var k = (24 + (38 - 24) * grow) / 38;                                   // drawn at 38 px, starts at the button's 24
      var edge = 24 * k + 4;                                                 // never over an edge (it starts wherever its button is)
      x = Math.max(Math.min(edge, from.x), Math.min(Math.max(w - edge, from.x), x));
      var fade = t < .68 ? 1 : 1 - (t - .68) / .32;
      frames.push({ offset: t, opacity: Math.max(0, fade), transform: 'translate3d(' + (x - 24).toFixed(1) + 'px,' + (y - 24).toFixed(1) + 'px,0) scale(' + k.toFixed(3) + ')' });
    }
    return frames;
  }
  function centreOf(el) { var r = el.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; }
  // The button's own face again, with a small spring.
  function settle(btn) {
    btn.classList.remove('away');
    var face = btn.firstChild;
    if (!face || calm.matches || !canMove) return;
    face.animate([{ transform: 'scale(.4)', opacity: 0 }, { transform: 'scale(1.16)', opacity: 1, offset: .55 }, { transform: 'scale(.95)', offset: .8 }, { transform: 'scale(1)', opacity: 1 }],
      { duration: 360, easing: 'ease-out' });
  }
  function endRest() {
    if (!rest) return;
    var r = rest; rest = null;
    clearTimeout(r.timer);
    if (r.motion) r.motion.cancel();
    if (r.fly && r.fly.parentNode) r.fly.parentNode.removeChild(r.fly);
    if (r.ring && r.ring.parentNode) r.ring.parentNode.removeChild(r.ring);
    rowButtons().forEach(function (b) { b.classList.remove('cool', 'lifted'); b.removeAttribute('aria-disabled'); });
    settle(r.btn);
  }
  function restFor(ms) {
    clearTimeout(rest.timer);
    rest.until = Date.now() + ms;
    rest.timer = setTimeout(endRest, ms);
  }
  function lift(emoji, btn) {
    endRest();
    rest = { btn: btn, ring: ringOn(btn, FLIGHT_MS), fly: null, motion: null };
    rowButtons().forEach(function (b) { b.classList.add('cool'); b.setAttribute('aria-disabled', 'true'); });
    btn.classList.add('lifted');
    restFor(FLIGHT_MS);
    if (navigator.vibrate) { try { navigator.vibrate(10); } catch (e) {} }
    if (calm.matches || !canMove) return;
    var f = document.createElement('span'); f.className = 'fly'; f.textContent = emoji;
    var frames = flightFrames(centreOf(btn));
    $('sky').appendChild(f);
    btn.classList.add('away');
    rest.fly = f;
    rest.motion = f.animate(frames, { duration: FLIGHT_MS, fill: 'forwards' });
  }
  // It did not go: back down into its button, and one line says so.
  function fallBack(r, line) {
    if (rest !== r) return;
    reactSay(line, true);
    var f = r.fly;
    if (!f) return endRest();
    // Let it leave the button first, so the fall is seen.
    setTimeout(function () {
      if (rest !== r) return;
      var now = f.getBoundingClientRect(), seen = getComputedStyle(f), home = centreOf(r.btn);
      var from = 'translate3d(' + (now.left + now.width / 2 - 24) + 'px,' + (now.top + now.height / 2 - 24) + 'px,0) scale(' + (now.width / 48) + ')', o = seen.opacity;
      r.motion.cancel();
      r.motion = f.animate([{ transform: from, opacity: o }, { transform: 'translate3d(' + (home.x - 24) + 'px,' + (home.y - 24) + 'px,0) scale(' + (24 / 38) + ')', opacity: 1 }],
        { duration: FALL_MS, easing: 'cubic-bezier(.5, 0, .8, .6)', fill: 'forwards' });
      restFor(FALL_MS);
    }, Math.max(0, 260 - (FLIGHT_MS - (r.until - Date.now()))));
  }
  function sendReaction(emoji, btn) {
    if (!code || !reactOn || rgate.closed || rest || !btn) return;
    lift(emoji, btn);
    var mine = rest;
    reactSay('');
    if (demo) return reactSay('Sent', calm.matches); // The review state never sends a reaction to a live room.
    var asked = code;
    api('POST', '/questions/' + asked + '/react', { emoji: emoji, device: DEVICE }).then(function (r) {
      if (code !== asked) return;
      if (r.status === 200) return reactSay('Sent', calm.matches);
      if (r.status === 404 && r.body && r.body.ended) { endedScreen(); return; }
      if (r.status === 409 && AR.roomFromRefusal(r.body)) { applyRoom(AR.roomFromRefusal(r.body)); return; }
      if (r.status === 409) { if (r.body && r.body.error === 'Reactions are off.') applyReactions(null); else refresh(); return; }
      // Too soon (another tab, or a whole hall on one address): that is rest, not an error.
      if (r.status === 429) { if (rest === mine) restFor(Math.max(mine.until - Date.now(), (r.body && r.body.retryMs) || 0)); return; }
      if (r.status === 400 && r.body && r.body.error === 'Pick one emoji.') return fallBack(mine, 'That is not an emoji.');
      if (r.status === 404) { refresh(); return; }
      fallBack(mine, 'Not sent. Try again.');
    }).catch(function () { if (code === asked) fallBack(mine, 'Not sent. Check your connection.'); });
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
    if (!reactOn || rest) return;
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
      applyAsks(r.body);
      if (r.body.room) applyRoom(r.body.room);
      if (typeof r.body.title === 'string') applyTitle(r.body.title);
      applyReactions(r.body.reactions);
      everyone = r.body.everyoneSees === true;
      if (typeof r.body.v === 'number') seenV = r.body.v;
      last = r.body.questions || [];
      listed = true;
      keepSent();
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
    placeholder(); setText($('listtitle'), L.heading); $('seg').hidden = !L.showOrder || (roomy && qs.length < 2);
    var none = !L.showOrder && words.mine || L.empty;
    if ($('empty').getAttribute('data-for') !== none) {   // line breaks as <br>, built with nodes, never as HTML
      var em = $('empty'); em.textContent = ''; em.setAttribute('data-for', none);
      none.split('\n').forEach(function (line, i) { if (i) em.appendChild(document.createElement('br')); em.appendChild(document.createTextNode(line)); });
    }
    $('empty').hidden = qs.length > 0 || closed || gate.kind === 'off';
    // No heading over nothing; a room on a computer keeps it over its empty card (a phone hides it, ask.css).
    $('listtitle').parentNode.hidden = !qs.length && !(roomy && !closed && gate.kind !== 'off');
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
      var st = q.status === 'shown' ? 'On screen now' : q.status === 'answered' ? 'Answered' : q.mine ? (roomy ? 'Your question' : 'Sent') : '';
      setText(it.tag, st); it.tag.hidden = !st;
      it.tag.className = st === 'Your question' ? 'tag yours' : 'tag';
      it.li.className = q.status === 'answered' || q.status === 'shown' ? q.status : '';
      var mine = !!voted[q.id];
      setText(it.n, String(q.votes));
      it.n.hidden = roomy && !q.votes;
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
    fit();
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
  var text = $('text'), sending = false;
  var sent = {};   // what this page has just sent, until the list it reads has it: {id: {q, until}}
  function keepSent() {
    Object.keys(sent).forEach(function (id) {
      if (last.some(function (q) { return q.id === id; }) || Date.now() > sent[id].until) delete sent[id];
      else last.push(sent[id].q);
    });
  }
  // Two lines, growing with the words to six (fewer where the keyboard leaves no room for Send under them).
  function grow() {
    if (roomy) return growRoom();
    text.style.height = '0';
    var seen = window.visualViewport ? window.visualViewport.height : window.innerHeight;
    var full = text.scrollHeight, h = Math.max(60, Math.min(full, 6 * 24 + 12, seen - 136));
    text.style.height = h + 'px';
    text.style.overflowY = full > h ? 'auto' : 'hidden';
  }
  function growRoom() {
    if (big) { text.style.height = ''; text.style.overflowY = 'auto'; return; }
    text.style.height = '0';
    var up = !!(kbState && kbState.up), full = text.scrollHeight, least = up ? 48 : narrow.matches ? 80 : 124;
    var h = Math.max(least, Math.min(full, 6 * 24 + 28, up ? seenHeight() - 150 : 6 * 24 + 28));
    text.style.height = h + 'px';
    text.style.overflowY = full > h ? 'auto' : 'hidden';
  }
  function counted() {
    var left = 280 - text.value.length, box = $('left').parentNode;
    $('left').textContent = String(left);
    box.hidden = left > 40;
    box.classList.toggle('low', left <= 20);
    $('send').classList.toggle('blank', !text.value.trim());
    grow();
  }
  text.addEventListener('input', function () { released = false; askMsg(''); counted(); });
  // With the keyboard up, pressing Send must not move the focus (and the page) before the press lands.
  $('send').addEventListener('mousedown', function (e) { if (roomy && kbState && kbState.up) e.preventDefault(); });
  // An error is seen; "thank you" is only spoken, the question in the list is the confirmation.
  function askMsg(t, bad) { var m = $('ask-msg'); m.textContent = t; m.classList.toggle('err', !!bad); m.classList.toggle('sr', !bad && !roomy); }
  function sendBusy(on) { sending = on; if (on) $('send').setAttribute('aria-busy', 'true'); else $('send').removeAttribute('aria-busy'); applyInputs(); }
  $('ask-form').addEventListener('submit', function (e) {
    e.preventDefault();
    if (sending) return;
    var q = text.value.trim(), name = savedName();
    if (!q) { askMsg('Write a question first.', true); text.focus(); return; }
    askMsg('');
    // Send closes the keyboard, so the reactions and their question are both seen.
    if (roomy && kbState && kbState.up && document.activeElement) document.activeElement.blur();
    sending = true; $('send').setAttribute('aria-busy', 'true');
    var asked = code;
    api('POST', '/questions/session/' + asked + '/question', { text: q, name: name, deviceId: DEVICE }).then(function (r) {
      sendBusy(false);
      if (code !== asked) return;
      if (r.status === 201) {
        released = true;
        text.value = ''; counted();
        askMsg(words.thanks);
        if (r.body && r.body.id) {
          var mine = { id: r.body.id, text: q, name: name, votes: 0, status: 'new', created: new Date().toISOString(), mine: true };
          sent[mine.id] = { q: mine, until: Date.now() + 8000 };
          if (!last.some(function (x) { return x.id === mine.id; })) last.push(mine);
          listed = true;
          render();
        }
        refresh();
      } else if (r.status === 404 && r.body && r.body.ended) {
        endedScreen();
      } else if (r.status === 409 && AR.roomFromRefusal(r.body)) {
        applyRoom(AR.roomFromRefusal(r.body));   // the typed words stay
      } else {
        askMsg((r.body && r.body.error) || 'That did not send. Try again.', true);
        if (r.status === 409) refresh();   // Questions switched off, or the room closed: the page says which
      }
    }).catch(function () { sendBusy(false); askMsg('No connection. Try again.', true); });
  });

  /* ---------- scan a QR code ---------- */
  var sheet = $('sheet'), cam = $('cam'), stream = null, scanning = false, detector = null, canvas = null, opener = null, errTimer = null;
  var hasCam = !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia) && window.isSecureContext !== false;
  $('scan-wrap').hidden = !(hasCam && window.matchMedia && window.matchMedia('(pointer: coarse)').matches);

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
