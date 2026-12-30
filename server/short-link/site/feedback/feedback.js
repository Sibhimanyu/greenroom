// The feedback page: Heresay's report is opened as soon as its script is here, and stays. Heresay has no "stay open"
// setting and says nothing on closing, so the page watches whether its window is there (its shadow root is open; only
// read) and opens it again when it goes without a report having been sent. Heresay keeps what was typed. Nothing is
// read from the address and nothing is added to the report.
(function () {
  var $ = function (id) { return document.getElementById(id); };
  var body = document.body;
  var started = Date.now(), done = false, timer;
  var root = null, up = false, sent = false, gaveUp = false, closes = [], seen = null;
  body.classList.add('open');

  function settle() { done = true; clearInterval(timer); }
  function failed() {
    if (done) return;
    settle();
    body.classList.remove('open');
    $('problem').hidden = false;
    $('again').hidden = false;
    layout();
  }

  // What is shown in the page itself, for when the window is not there.
  function show() {
    body.classList.toggle('open', up);
    $('thanks').hidden = !sent;
    $('another').hidden = !sent || up;
    $('write').hidden = up || sent;
    layout();
  }

  // A phone: where the sheet's top is, and whether a picture still fits above the words.
  var sizes = window.ResizeObserver ? new ResizeObserver(layout) : null;
  function layout() {
    var panel = root && root.querySelector('.scrim > .panel');
    if (sizes && panel !== seen) { sizes.disconnect(); if (panel) sizes.observe(panel); seen = panel; }
    if (window.innerWidth >= 600) return;
    var view = window.visualViewport, shown = view ? view.offsetTop + view.height : window.innerHeight;
    var bottom = window.innerHeight;
    if (body.classList.contains('open')) {
      bottom = Math.min(panel ? panel.offsetTop : window.innerHeight - 405, shown);
      document.documentElement.style.setProperty('--sheet', bottom + 'px');
    }
    // 52: the logo bar. 24: each gap. 110: the least a picture is worth.
    var words = document.querySelector('.head').offsetHeight;
    var action = body.classList.contains('open') ? 0 : document.querySelector('.mid').offsetHeight + 24;
    var free = bottom - 52;
    body.classList.toggle('nopic', free - words - action - 72 < 110);
    body.classList.toggle('tight', free - words - action < 16);
  }

  function open() { window.Heresay.open(); }
  function look() {
    var now = !!root.querySelector('.scrim');
    if (now === up) { layout(); return; }
    up = now;
    if (up) { sent = false; if (gaveUp) { gaveUp = false; closes = []; } show(); return; }
    if (!sent && !gaveUp) {
      var at = Date.now();
      closes = closes.filter(function (t) { return at - t < 2000; }).concat(at);
      // Closed over and over: somebody, or something, wants it shut.
      if (closes.length > 3) gaveUp = true;
      // Not while the person is elsewhere: opening takes the keyboard's place.
      else if (document.hasFocus()) { open(); look(); return; }
      else window.addEventListener('focus', function () { if (!up && !sent && !gaveUp) open(); }, { once: true });
    }
    show();
  }

  function ready() {
    if (done || !window.Heresay || typeof window.Heresay.open !== 'function') return;
    settle();
    if (typeof window.Heresay.on === 'function') {
      // Their own "Sent" view stands; the page thanks once it is closed.
      window.Heresay.on('sent', function () {
        sent = true;
        $('thanks').textContent = 'Thank you.';
        show();
      });
    }
    open();
    var host = document.querySelector('[data-feedback-sdk]');
    root = host && host.shadowRoot;
    if (root && window.MutationObserver && root.querySelector('.scrim')) {
      up = true;
      new MutationObserver(look).observe(root, { childList: true, subtree: true });
      show();
    } else {
      // It cannot be watched: the button stays under the window, for when that is closed.
      root = null;
      body.classList.remove('open');
      $('write').hidden = false;
      layout();
    }
  }

  // A script that fails to load says so on itself, and the event does not travel up: it is caught on the way down.
  window.addEventListener('error', function (e) {
    if (e.target && e.target.tagName === 'SCRIPT' && e.target.hasAttribute('data-key')) failed();
  }, true);
  window.addEventListener('resize', layout);
  if (window.visualViewport) window.visualViewport.addEventListener('resize', layout);
  if (document.fonts) document.fonts.ready.then(layout);
  $('again').addEventListener('click', function () { location.reload(); });
  layout();
  timer = setInterval(function () {
    ready();
    if (!done && Date.now() - started > 12000) failed();
  }, 100);
})();
