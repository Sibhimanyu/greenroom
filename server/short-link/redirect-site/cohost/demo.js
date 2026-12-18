function slateTarget(pathname, search, hash) {
  var ORIGIN = 'https://greenroom.catalystappsail.in';
  var p = String(pathname || '/').replace(/[\\\s]/g, '').replace(/^\/+/, '/');
  if (p.charAt(0) !== '/') p = '/' + p;
  p = p.replace(/index\.html$/, '');
  var s = String(search || '');
  var h = String(hash || '');
  var m = /^\/([0-9]{6})\/?$/.exec(p);
  if (m) { p = '/ask/'; h = '#' + m[1]; }
  if (s) {
    var kept = s.replace(/^\?/, '').split('&').filter(function (kv) { return kv && kv !== 'home=1'; });
    s = kept.length ? '?' + kept.join('&') : '';
  }
  if (h === '#') h = '';
  return ORIGIN + p + s + h;
}
location.replace(slateTarget(location.pathname, location.search, location.hash));
