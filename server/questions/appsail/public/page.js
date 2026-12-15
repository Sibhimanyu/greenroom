'use strict';
// Audience page. No frameworks. Everything from the server is put on the page
// with textContent, never as HTML.
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var ALPHABET = /[^23456789ABCDEFGHJKMNPQRSTUVWXYZ]/g;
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

  function api(method, path, body) {
    return fetch('/api' + path, {
      method: method, cache: 'no-store',
      headers: body ? { 'Content-Type': 'application/json' } : {},
      body: body ? JSON.stringify(body) : undefined,
    }).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) { return { status: r.status, body: j }; });
    });
  }

  function codeFromUrl() {
    var m = location.pathname.match(/^\/([A-Za-z0-9]{6})\/?$/);
    var raw = (m && m[1]) || location.hash.replace(/^#/, '') || new URLSearchParams(location.search).get('c') || '';
    return raw.toUpperCase().replace(ALPHABET, '').slice(0, 6);
  }

  /* ---------- enter the code ---------- */
  function showEnter(message) {
    $('room').hidden = true; $('enter').hidden = false;
    $('enter-msg').textContent = message || '';
    $('code').focus();
  }
  $('code').addEventListener('input', function () {
    this.value = this.value.toUpperCase().replace(ALPHABET, '').slice(0, 6);
  });
  $('enter-form').addEventListener('submit', function (e) {
    e.preventDefault();
    var c = $('code').value;
    if (c.length !== 6) return showEnter('The code has six letters and numbers.');
    join(c);
  });

  /* ---------- the room ---------- */
  var code = null, timer = null, live = null, sseOpen = false, voted = {}, busy = false;

  function join(c) {
    $('enter-msg').textContent = 'Looking for it...';
    api('GET', '/questions/session/' + c).then(function (r) {
      if (r.status !== 200) return showEnter("We can't find that code. Check it and try again.");
      code = c;
      history.replaceState(null, '', '/' + c);
      try { voted = JSON.parse(store.get('gr.voted.' + c) || '{}'); } catch (e) { voted = {}; }
      $('enter').hidden = true; $('room').hidden = false;
      $('title').textContent = r.body.title || 'Ask a question';
      document.title = r.body.title || 'Ask a question';
      $('name').value = store.get('gr.name') || '';
      setClosed(!r.body.open);
      refresh(); schedule(); openStream();
    }).catch(function () { showEnter('No connection. Try again.'); });
  }

  function setClosed(closed) {
    $('closed').hidden = !closed;
    $('send').disabled = closed; $('text').disabled = closed;
    document.body.classList.toggle('closed', closed);
  }

  function schedule() {
    clearTimeout(timer);
    // Polling is the fallback: quick when the live stream is down, a slow safety net when it is up.
    timer = setTimeout(function () { refresh(); schedule(); }, sseOpen ? 30000 : 4000);
  }

  function openStream() {
    if (!window.EventSource || live) return;
    live = new EventSource('/api/questions/session/' + code + '/stream');
    live.onopen = function () { sseOpen = true; };
    live.addEventListener('change', function () { refresh(); });
    live.onerror = function () { sseOpen = false; };
  }

  function refresh() {
    if (!code || busy) return;
    busy = true;
    api('GET', '/questions/session/' + code + '/public').then(function (r) {
      busy = false;
      if (r.status === 404) return showEnter('That session has ended.');
      if (r.status !== 200) return;
      setClosed(!r.body.open);
      render(r.body.questions || []);
    }).catch(function () { busy = false; });
  }

  function render(qs) {
    var ul = $('list');
    ul.textContent = '';
    $('empty').hidden = qs.length > 0;
    qs.forEach(function (q) {
      var li = document.createElement('li');
      if (q.status === 'answered' || q.status === 'shown') li.className = q.status;
      var body = document.createElement('div'); body.className = 'body';
      var p = document.createElement('p'); p.className = 'q'; p.textContent = q.text;
      body.appendChild(p);
      if (q.name) { var w = document.createElement('p'); w.className = 'who'; w.textContent = q.name; body.appendChild(w); }
      if (q.status === 'shown' || q.status === 'answered') {
        var t = document.createElement('span'); t.className = 'tag';
        t.textContent = q.status === 'shown' ? 'On screen now' : 'Answered';
        body.appendChild(t);
      }
      var b = document.createElement('button');
      var mine = !!voted[q.id];
      b.className = 'vote' + (mine ? ' on' : ''); b.type = 'button';
      b.disabled = mine || document.body.classList.contains('closed');
      b.setAttribute('aria-label', (mine ? 'You voted. ' : 'Vote for this question. ') + q.votes + ' votes');
      var up = document.createElement('span'); up.textContent = '▲';
      var n = document.createElement('span'); n.className = 'n'; n.textContent = String(q.votes);
      b.appendChild(up); b.appendChild(n);
      b.addEventListener('click', function () { vote(q.id); });
      li.appendChild(body); li.appendChild(b); ul.appendChild(li);
    });
  }

  function vote(id) {
    voted[id] = 1; store.set('gr.voted.' + code, JSON.stringify(voted));
    api('POST', '/questions/question/' + id + '/vote', { deviceId: DEVICE }).then(function (r) {
      if (r.status === 429) { delete voted[id]; store.set('gr.voted.' + code, JSON.stringify(voted)); }
      refresh();
    });
  }

  $('text').addEventListener('input', function () { $('left').textContent = String(280 - this.value.length); });
  $('ask-form').addEventListener('submit', function (e) {
    e.preventDefault();
    var text = $('text').value.trim(), name = $('name').value.trim();
    if (!text) { $('ask-msg').textContent = 'Write a question first.'; return; }
    store.set('gr.name', name);
    $('send').disabled = true;
    api('POST', '/questions/session/' + code + '/question', { text: text, name: name, deviceId: DEVICE }).then(function (r) {
      $('send').disabled = document.body.classList.contains('closed');
      if (r.status === 201) {
        $('text').value = ''; $('left').textContent = '280';
        $('ask-msg').textContent = 'Sent. Thank you.';
        refresh();
      } else {
        $('ask-msg').textContent = (r.body && r.body.error) || 'That did not send. Try again.';
      }
    }).catch(function () { $('send').disabled = false; $('ask-msg').textContent = 'No connection. Try again.'; });
  });

  var start = codeFromUrl();
  if (start.length === 6) join(start); else showEnter();
})();
