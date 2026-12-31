'use strict';
// "Anyone with the link" (server/questions/appsail/any-link.js). The address after # is never sent with the page itself.
// The only picture is the one the cloud copy already holds of this very video, when it has one.
(function () {
  const token = location.hash.slice(1);
  const name = document.getElementById('name'), line = document.getElementById('line'), problem = document.getElementById('problem');
  const video = document.getElementById('video'), again = document.getElementById('again');
  const OFF = 'This link is off, or never was.';
  let length = '', at = 0, reloaded = 0;
  const clock = (s) => {
    if (!(s > 0)) return '';
    const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, two = (n) => String(n).padStart(2, '0');
    return (h ? h + ':' + two(m) : m) + ':' + two(Math.floor(s % 60));
  };
  const status = (words) => { line.textContent = words; line.hidden = !words; };
  const hideVideo = () => { video.hidden = true; video.removeAttribute('src'); video.removeAttribute('poster'); video.load(); };
  // Nothing to watch: say why, and offer another try where one can help.
  function stop(words, retry) {
    hideVideo();
    // Off: not even the name stays on the page.
    if (words === OFF) { name.textContent = 'A recording'; document.title = 'A recording · Greenroom'; }
    status('');
    problem.textContent = words;
    problem.hidden = false;
    again.hidden = !retry;
  }

  // A recording made in Greenroom Rooms has a page of its own (rooms.js): told by the service's answer, or by `?rooms` in the
  // address, which only such a link's carries (a link that is off answers nothing). Every other link stays here.
  function toRooms(first) {
    window.GrWatchFirst = first;
    const s = document.createElement('script');
    s.src = '/watch/rooms.js';
    s.onerror = () => stop('That did not work. Reload the page.', false);
    document.head.append(s);
  }

  // Asks what the link opens now. Null after saying why not, or after handing over to the Rooms page.
  async function ask() {
    let r;
    try { r = await fetch('/api/anylink/v', { headers: { Accept: 'application/json', 'X-Watch-Token': token }, cache: 'no-store' }); } catch (_) {
      stop('No connection. Check your network and try again.', true);
      return null;
    }
    const body = await r.json().catch(() => ({}));
    if (body.rooms) { toRooms({ status: r.status, body }); return null; }
    if (r.status === 200 && body.url) return body;
    if (r.status === 404 && /link is off/.test(body.error || '')) stop(OFF, false);
    else if (r.status === 404 && body.code === 'deleted') stop(body.error, false);
    else if (r.status === 404 && /not ready/.test(body.error || '')) stop('The video is not ready yet. Try again in a little while.', true);
    else if (r.status === 404) stop(OFF, false);
    else stop(body.error || 'That did not work. Try again.', true);
    return null;
  }

  async function open() {
    problem.hidden = true;
    again.hidden = true;
    status('Opening…');
    const got = await ask();
    if (!got) return;
    const title = got.name || 'A recording';
    name.textContent = title;
    document.title = title + ' · Greenroom';
    video.setAttribute('aria-label', title + ', video');
    length = clock(got.lengthSeconds);
    status('Loading the video…');
    if (got.picture) video.poster = got.picture; else video.removeAttribute('poster');
    video.src = got.url + (at > 0 ? '#t=' + Math.floor(at) : '');
    video.hidden = false;
  }

  const ready = () => { if (problem.hidden) status(length); };
  video.addEventListener('loadeddata', ready);
  video.addEventListener('playing', ready);
  video.addEventListener('pause', ready);
  video.addEventListener('waiting', () => status('Loading the video…'));
  video.addEventListener('timeupdate', () => { if (video.currentTime > 0) at = video.currentTime; });
  // The link may have been turned off, the ticket run out or the network gone: ask which. A ticket that ran out is
  // replaced and the video goes on where it was, once in half a minute at most.
  video.addEventListener('error', async () => {
    if (!video.getAttribute('src')) return;
    const playing = !video.paused;
    hideVideo();
    if (Date.now() - reloaded > 30000) {
      reloaded = Date.now();
      await open();
      if (playing && !video.hidden) video.play().catch(() => {});
    } else if (await ask()) stop('The video stopped. Try again.', true);
  });
  again.addEventListener('click', open);
  window.addEventListener('hashchange', () => location.reload());

  if (/^\?rooms(&|$)/.test(location.search)) toRooms(null);
  else if (!/^[A-Za-z0-9_-]{43}$/.test(token)) stop(OFF, false);
  else open();
})();
