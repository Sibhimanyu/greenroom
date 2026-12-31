'use strict';
// "Anyone with the link" for a recording made in Greenroom Rooms: the Rooms look and the shared player (shared/player.js).
// watch.js hands over here; a link from the everyday Greenroom never loads this file. Nothing is shown that watch.js does
// not show: the name, the length, the video and its own poster.
(function () {
  const token = location.hash.slice(1);
  let first = window.GrWatchFirst, player = null, known = false;

  const el = (tag, attrs, ...kids) => {
    const n = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) n.setAttribute(k, v);
    n.append(...kids);
    return n;
  };
  const clock = (s) => {
    if (!(s > 0)) return '';
    const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, two = (n) => String(n).padStart(2, '0');
    return (h ? h + ':' + two(m) : m) + ':' + two(Math.floor(s % 60));
  };

  // What happened and what to do, each said once. `retry`: another try can help.
  const SAY = {
    deleted: { head: 'This video was deleted.', line: '' },
    off: { head: 'This link is off', line: 'It was turned off, or never was. Ask whoever sent it for a new one.' },
    notready: { head: 'Still being made', line: 'The video is not ready yet. Try again in a little while.', retry: true },
    offline: { head: 'No connection', line: 'Check your network and try again.', retry: true },
    away: { head: 'Greenroom can\u2019t be reached', line: 'Try again in a moment.', retry: true },
    busylink: { head: 'Too many tries', line: 'This link was opened many times just now. Try again in a minute.', retry: true },
    busy: { head: 'Too many tries', line: 'There were many tries from your network. Try again later.', retry: true },
  };
  function kindOf(status, body) {
    const error = body.error || '';
    if (status === 404 && body.code === 'deleted') return 'deleted';
    if (status === 404) return /not ready/.test(error) ? 'notready' : 'off';
    if (status === 429) return /at this link/.test(error) ? 'busylink' : 'busy';
    return 'away';
  }

  // {video: the answer} or {kind: a key of SAY}.
  async function ask() {
    if (!/^[A-Za-z0-9_-]{43}$/.test(token)) return { kind: 'off' };
    let got = first;
    first = null;
    if (!got) {
      try {
        const r = await fetch('/api/anylink/v', { headers: { Accept: 'application/json', 'X-Watch-Token': token }, cache: 'no-store' });
        got = { status: r.status, body: await r.json().catch(() => ({})) };
      } catch (_) { return { kind: 'offline' }; }
    }
    return got.status === 200 && got.body.url ? { video: got.body } : { kind: kindOf(got.status, got.body) };
  }

  const main = el('main', { class: 'w' });
  const box = el('div', { class: 'w-box' });
  const name = el('h1', { class: 'w-name' });
  const line = el('p', { class: 'w-line', role: 'status' });
  const stateHead = el('h1'), stateLine = el('p'), again = el('button', { type: 'button', class: 'pill deep' }, 'Try again');
  const state = el('div', { class: 'w-state', role: 'alert' }, stateHead, stateLine, again);

  // No video to show: the page's own words in the picture's place. A link that is off loses the name too.
  function stop(kind) {
    const s = SAY[kind];
    if (player) { player.destroy(); player = null; }
    known = false;
    box.hidden = name.hidden = line.hidden = true;
    stateHead.textContent = s.head;
    stateLine.textContent = s.line;
    again.hidden = !s.retry;
    state.hidden = false;
    document.title = s.head + ' · Greenroom';
  }

  // The player asks this at first, when a video fails and when its address has run out.
  async function source() {
    const got = await ask();
    if (!got.video) {
      // A video already named keeps its page: the words go over the picture. Off is off: nothing stays.
      if (known && got.kind !== 'off' && got.kind !== 'deleted') return { words: SAY[got.kind].head, line: SAY[got.kind].line, retry: true };
      stop(got.kind);
      return null;
    }
    const v = got.video, title = v.name || 'A recording';
    known = true;
    name.textContent = title;
    name.hidden = false;
    line.textContent = clock(v.lengthSeconds);
    line.hidden = !line.textContent;
    document.title = title + ' · Greenroom';
    player.video.setAttribute('aria-label', title + ', video');
    // The address lasts ten minutes by the service's clock; counted here by this one's, which may be set wrong.
    return { url: v.url, poster: v.picture, expiresAt: Date.now() + 9 * 60 * 1000 };
  }

  function open() {
    state.hidden = true;
    box.hidden = line.hidden = false;
    name.hidden = true;
    line.textContent = 'Opening\u2026';
    document.title = 'A recording · Greenroom';
    main.style.removeProperty('--grp-ratio');
    player = window.GrPlayer.make({ label: 'Recording, video', source, shape: (ratio) => main.style.setProperty('--grp-ratio', String(ratio)) });
    box.replaceChildren(player.el);
    player.start();
  }

  const load = (tag, attrs) => new Promise((done, failed) => {
    const n = el(tag, attrs);
    n.onload = done;
    n.onerror = failed;
    document.head.append(n);
  });
  const sheet = (href) => load('link', { rel: 'stylesheet', href });
  const old = [...document.querySelectorAll('link[rel="stylesheet"]')];
  Promise.all([sheet('/rooms/look.css'), sheet('/shared/player.css'), sheet('/watch/rooms.css'), load('script', { src: '/shared/player.js' })]).then(() => {
    old.forEach((n) => n.remove());
    document.querySelector('meta[name="theme-color"]').setAttribute('content', '#FFFFFF');
    main.append(box, name, line, state);
    const logo = el('div', { class: 'logo' }, el('img', { src: '/logo.svg', alt: 'Greenroom' }));
    document.body.replaceChildren(el('header', { class: 'top' }, logo), main);
    again.addEventListener('click', open);
    open();
  }, () => {
    const p = document.getElementById('problem');
    document.getElementById('line').hidden = true;
    p.textContent = 'That did not work. Reload the page.';
    p.hidden = false;
  });
})();
