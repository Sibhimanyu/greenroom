'use strict';
// The upload trial itself (lab-crew.md CR40). Junk bytes only, in one new folder in the person's own WorkDrive, made with the main
// connection; the upload calls use the narrow token, as the laptop would. At the end that folder, by the id this run made, goes to the
// trash, and nothing else is ever changed, listed or deleted (My Folders is listed once with the narrow token: its status code only).
//   runTrial({main(), grant, send, renewMain(), origin, record(row), signal, sleep, clock, unit, waitMs, wait}) -> findings
const crypto = require('node:crypto');
const T = require('./upload-trial-rules');
const { sameAccount } = require('./upload-permission');

const ok = (r) => r.status >= 200 && r.status < 300;
// true: done. false: WorkDrive said no. null: no answer, or trouble that says nothing about the permission.
const answer = (r) => (ok(r) ? true : r.status >= 400 && r.status < 500 && r.status !== 429 ? false : null);
const PATCH_TYPE = { 'Content-Type': 'application/vnd.api+json' };

class Stopped extends Error {}

async function runTrial({ main, grant, send, renewMain, origin, record, signal, sleep, clock = Date.now, unit = 1 << 20, waitMs = 70 * 60 * 1000, wait = false }) {
  const found = { can: {} };
  const budget = 1400 * unit;
  let spent = 0, t = null, narrow = grant.access(), folder = '';
  const spend = (n) => { if (spent + n > budget) return false; spent += n; return true; };
  const stopped = () => { if (signal.aborted) throw new Stopped(); };

  // One call to WorkDrive and its row. who: 'narrow' | 'main' | a token. quiet: nothing but the status and code is kept.
  async function call(step, who, { method = 'GET', url, headers = {}, body = null, timeout, sink, bytes, facts, quiet = false, cleanup = false, label }) {
    if (!cleanup) stopped();
    const token = who === 'main' ? (await main()).accessToken : who === 'narrow' ? narrow : who;
    const r = await send({ method, url, headers: { Authorization: 'Zoho-oauthtoken ' + token, Accept: 'application/vnd.api+json', ...headers }, body, timeout, sink, signal: cleanup ? null : signal });
    if (!cleanup) stopped();
    const row = { step, who: who === 'main' ? 'main' : 'narrow', status: r.status, code: r.code || (quiet && ok(r) ? '' : T.codeOf(r.json)), ms: r.ms };
    if (label) row.what = label;
    if (bytes !== undefined) row.bytes = bytes;
    if (!quiet) {
      const more = facts ? facts(r) : {};
      if (Object.keys(more).length) row.facts = more;
      if (r.json) row.fields = T.keysOf(r.json);
    }
    record(row);
    return r;
  }
  const note = (step, what, facts) => record({ step, what, ...(facts ? { facts } : {}) });

  const api = (p, q) => `${t.api}/workdrive/api/v1/${p}${q ? '?' + new URLSearchParams(q) : ''}`;
  const sessionOf = (r) => ({ ok: ok(r), id: ok(r) ? String(T.find(r.json, 'upload_id') || '') : '', chunk: T.num(T.find(r.json, 'chunk_size')) });
  const create = async (step, who, name, size, label, conflict = 'fail') => sessionOf(await call(step, who, { method: 'POST', url: api('uploadsession/create', { parent_id: folder, file_name: name, size: String(size), name_conflict: conflict }), bytes: size, label, facts: (r) => T.sessionFacts(r.json, clock()) }));
  const progress = (step, who, id, label) => call(step, who, { url: api('uploadsession', { upload_id: id }), label, facts: (r) => T.sessionFacts(r.json, clock()) });
  const commit = (step, who, s, name, label) => call(step, who, { method: 'POST', url: api('uploadsession/commit', { upload_id: s.id, parent_id: folder, file_name: name, name_conflict: 'fail' }), label, facts: (r) => ({ namesTheFile: !!T.find(r.json, 'resource_id') }) });
  // Bytes [from, to) of a file of `size` junk bytes made from `name`.
  async function chunk(step, who, s, name, size, from, to, label) {
    if (!spend(to - from)) { note(step, 'skipped: the data limit of the trial is reached'); return { status: -1 }; }
    return call(step, who, {
      method: 'POST', url: `${t.upload}/workdrive-api/v1/stream/upload`, bytes: to - from, label, timeout: 10 * 60 * 1000,
      headers: { 'upload-id': s.id, 'Content-Range': `bytes ${from}-${to - 1}/${size}`, 'Content-Length': to - from, 'Content-Type': 'application/octet-stream', 'x-streammode': '1' },
      body: T.pieces(name, from, to), facts: (r) => T.sessionFacts(r.json, clock()),
    });
  }
  // The single-request upload: what a file too small for chunks needs.
  async function whole(step, who, parent, name, size, { override = false, label, quiet } = {}) {
    const edge = 'greenroom-' + crypto.randomBytes(12).toString('hex');
    const head = `--${edge}\r\nContent-Disposition: form-data; name="parent_id"\r\n\r\n${parent}\r\n--${edge}\r\nContent-Disposition: form-data; name="override-name-exist"\r\n\r\n${override}\r\n--${edge}\r\nContent-Disposition: form-data; name="content"; filename="${name}"\r\nContent-Type: application/octet-stream\r\n\r\n`;
    spend(size);
    return call(step, who, { method: 'POST', url: api('upload'), headers: { 'Content-Type': 'multipart/form-data; boundary=' + edge }, body: Buffer.concat([Buffer.from(head), ...T.pieces(name, 0, size), Buffer.from(`\r\n--${edge}--\r\n`)]), bytes: size, label, quiet, timeout: 5 * 60 * 1000 });
  }
  const list = async (id) => {
    const r = await call('look', 'main', { url: api(`files/${id}/files`) + '?page%5Blimit%5D=50&page%5Boffset%5D=0', facts: (x) => ({ items: ((x.json && x.json.data) || []).length }) });
    return ((r.json && r.json.data) || []).filter((d) => !['51', '61'].includes(String((d.attributes || {}).status))).map((d) => ({ id: String(d.id), name: String((d.attributes || {}).name || '') }));
  };
  const info = (step, fileId, mine) => call(step, 'main', { url: api(`files/${fileId}`), facts: (r) => ({ size: T.num(T.find(r.json, 'size_in_bytes')), ...(mine ? T.checksumFields(r.json, mine) : {}) }) });

  // d. After a commit, with the main token: size, checksum fields, and the bytes themselves.
  async function check(step, name, size, { download = true } = {}) {
    const file = (await list(folder)).find((f) => f.name === name);
    if (!file) { note(step, 'the file is not in the folder'); return false; }
    const mine = T.hashes(name, size);
    const r = await info(step + ' info', file.id, mine);
    let good = T.num(T.find(r.json, 'size_in_bytes')) === size;
    if (download && spend(size)) {
      const sum = crypto.createHash('sha256');
      let got = 0;
      await call(step + ' download', 'main', { url: `${t.download}/v1/workdrive/download/${file.id}`, headers: { Accept: '*/*' }, sink: (c) => { sum.update(c); got += c.length; }, timeout: 10 * 60 * 1000, bytes: size, facts: (x) => ({ received: got, sha256Matches: ok(x) && (good = sum.digest().equals(mine.sha256)) }) });
    }
    note(step + ' result', good ? 'the file is right' : 'the file is NOT right', { sizeExpected: size, ok: good });
    return good;
  }

  async function renewNarrow(step) {
    stopped();
    const old = narrow;
    const r = await grant.fresh(signal);
    record({ step, who: 'narrow', status: r.status, code: T.codeOf(r.json), ms: r.ms, facts: { expiresInSeconds: r.facts.expiresIn, scopes: r.facts.scopes, newToken: r.ok && r.token !== old } });
    if (r.ok) narrow = r.token;
    return old;
  }

  async function prepare() {
    // Asked first: main() would forget a connection Zoho no longer takes, and this only looks.
    const renewed = await renewMain(signal);
    record({ step: 'setup', what: 'the main connection still renews after the second approval', status: renewed.status, code: renewed.code, facts: { ok: renewed.ok } });
    found.mainStillWorks = renewed.ok;
    if (!renewed.ok) { note('setup', 'stopped: the main WorkDrive connection did not renew'); return ''; }
    t = await main();
    note('setup', 'where the calls go', { dc: t.dc, api: new URL(t.api).host, upload: new URL(t.upload).host, download: new URL(t.download).host });
    note('setup', 'the narrow token as Zoho reported it', { expiresInSeconds: grant.facts.expiresIn, scopes: grant.facts.scopes, dc: grant.dc });
    // My Folders, as the Mac app finds it.
    const me = await call('setup', 'main', { url: api('users/me'), quiet: true });
    let mine = String(T.find(me.json, 'privatespace_id') || '');
    const zuid = String((me.json && me.json.data && me.json.data.id) || '');
    if (!mine && zuid) mine = String(((((await call('setup', 'main', { url: api(`users/${zuid}/privatespace`), quiet: true })).json || {}).data || [])[0] || {}).id || '');
    if (!mine) { note('setup', 'My Folders was not found: nothing was made'); return ''; }
    const name = 'Greenroom Lab upload trial ' + new Date(clock()).toISOString().slice(0, 19).replace('T', ' ').replace(/:/g, '-') + ' UTC';
    const made = await call('setup', 'main', { method: 'POST', url: api('files'), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { parent_id: mine, name }, type: 'files' } }), label: 'make the trial folder', cleanup: true });
    folder = ok(made) ? String((made.json && made.json.data && made.json.data.id) || '') : '';
    found.folderName = name;
    return mine;
  }

  async function steps(root) {
    const U = unit;
    const small = 'small.bin';
    const proven = await sameAccount((id) => whole('a small file, one request', 'narrow', id, small, U), folder);
    const mayCreate = grant.facts.scopes.includes('WorkDrive.files.CREATE');
    // a. Sessions. A small file is refused whoever asks, so the smallest size is looked for first, with the main token.
    await create('a session 1 MiB', 'main', 'a-1.bin', U);
    let least = 0, cs = 0;
    for (const n of [40, 64, 100, 128, 200]) {
      const s = await create('a smallest session', 'main', `a-${n}.bin`, n * U, n + ' MiB');
      if (s.id) { least = n * U; cs = Math.min(Math.max(s.chunk || 64 * U, U), 64 * U); break; }
    }
    const big = await create('a session 200 MiB', 'narrow', 'a-200n.bin', 200 * U);
    await create('a session 3 GiB (nothing is sent)', 'main', 'a-3g.bin', 3072 * U);
    found.sameAccount = proven || big.ok ? true : mayCreate ? false : null;
    if (!proven) await whole('a small file, one request', 'main', folder, small, U);   // for the steps with the same name
    if (!least) { note('a', 'stopped: no session could be made'); return; }
    const size = Math.max(least, 2 * cs) + U;   // at least three chunks
    // Chunks of `piece` bytes from `from` on, in order; ends at the first that is refused.
    async function rest(step, who, s, name, from, piece = cs) {
      let r = null;
      for (let at = from; at < size; at += piece) { r = await chunk(step, who, s, name, size, at, Math.min(at + piece, size)); if (!ok(r)) break; }
      return r;
    }

    // g, begun first so that the wait overlaps the rest: one chunk now, the rest after 70 minutes.
    let late = null;
    if (wait) {
      const s = await create('g session', 'main', 'g.bin', size);
      if (s.id && ok(await chunk('g chunk 1', 'narrow', s, 'g.bin', size, 0, cs))) late = { s, at: clock(), token: narrow };
    }

    // b. The server creates and commits, the laptop only sends.
    const A = await create('b session (main creates)', 'main', 'b.bin', size);
    if (A.id) {
      const first = await chunk('b chunk 1', 'narrow', A, 'b.bin', size, 0, cs);
      await progress('b progress', 'narrow', A.id, 'read with the narrow token');
      await progress('b progress', 'main', A.id, 'read with the main token');
      await renewNarrow('b fresh narrow token');
      const last = ok(first) ? await rest('b next chunk', 'narrow', A, 'b.bin', cs) : first;
      const right = ok(last) && ok(await commit('b commit', 'main', A, 'b.bin', 'main commits')) && await check('d main creates, narrow sends', 'b.bin', size);
      found.chunksOnly = right ? true : answer(last) === false ? false : null;
    }
    // b. Can the narrow token do it all?
    const B = await create('b session (narrow creates)', 'narrow', 'all.bin', size);
    if (B.id) {
      const last = await rest('b all-narrow chunk', 'narrow', B, 'all.bin', 0);
      const done = ok(last) ? await commit('b all-narrow commit', 'narrow', B, 'all.bin', 'narrow commits') : last;
      const right = ok(done) && await check('d narrow does all', 'all.bin', size, { download: false });
      found.narrowAll = right ? true : answer(done) === false ? false : null;
    } else if (found.sameAccount !== false) found.narrowAll = false;

    // c. Chunks smaller than chunk_size.
    const C = await create('c session for small chunks', 'main', 'c.bin', size);
    if (C.id && found.chunksOnly !== false) {
      const first = await chunk('c chunk of 1 MiB', 'narrow', C, 'c.bin', size, 0, U);
      await progress('c progress after it', 'main', C.id);
      let good = ok(first) && ok(await rest('c chunk of 8 MiB', 'narrow', C, 'c.bin', U, 8 * U));
      if (good) good = ok(await commit('c commit', 'main', C, 'c.bin')) && await check('d small chunks', 'c.bin', size, { download: false });
      found.smallChunks = good ? true : answer(first) === null ? null : false;
    }
    // c. Out of order, early commit, a chunk twice, commit twice.
    const D = await create('c session for repeats', 'main', 'r.bin', size);
    if (D.id && found.chunksOnly !== false) {
      await commit('c commit with nothing sent', 'main', D, 'r.bin');
      await chunk('c chunk 2 first (out of order)', 'narrow', D, 'r.bin', size, cs, 2 * cs);
      await chunk('c chunk 1', 'narrow', D, 'r.bin', size, 0, cs);
      await chunk('c chunk 1 again', 'narrow', D, 'r.bin', size, 0, cs);
      await progress('c progress after the repeat', 'main', D.id);
      await commit('c commit early', 'main', D, 'r.bin');
      await rest('c next chunk', 'narrow', D, 'r.bin', cs);
      await commit('c commit', 'main', D, 'r.bin');
      await commit('c commit again', 'main', D, 'r.bin');
      await check('d after the repeats', 'r.bin', size, { download: false });
    }
    // c. A file too small for chunks, as one stream to the upload address (the way in that may need no more than the chunks do).
    const streamed = await call('c small file as one stream', 'narrow', {
      method: 'POST', url: `${t.upload}/workdrive-api/v1/stream/upload`, bytes: 2 * U, timeout: 5 * 60 * 1000,
      headers: { 'upload-id': crypto.randomBytes(12).toString('hex'), 'x-filename': 'stream.bin', 'x-parent_id': folder, 'x-override-name-exist': 'false', 'x-streammode': '1', 'Content-Length': 2 * U, 'Content-Type': 'application/octet-stream' },
      body: T.pieces('stream.bin', 0, 2 * U),
    });
    spend(2 * U);
    found.smallStream = ok(streamed) ? await check('d small stream', 'stream.bin', 2 * U) : answer(streamed);
    // c. The same name again.
    await create('c session, same name (fail)', 'narrow', 'b.bin', size);
    await create('c session, same name (update, nothing is sent)', 'narrow', 'b.bin', size, undefined, 'update');
    await whole('c same name again, one request', 'narrow', folder, small, U);
    const over = await whole('c same name, told to replace', 'narrow', folder, small, 2 * U, { override: true });
    const kept = (await list(folder)).filter((f) => f.name === small);
    let replaced = false;
    for (const f of kept) replaced = T.num(T.find((await info('c the small file afterwards', f.id)).json, 'size_in_bytes')) === 2 * U || replaced;
    found.can.overwrite = ok(over) ? replaced : answer(over) === null ? null : false;

    // e. What the narrow token must not be able to do: this trial's folder and files only.
    const sub = await call('e setup', 'main', { method: 'POST', url: api('files'), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { parent_id: folder, name: 'inside' }, type: 'files' } }) });
    const inside = String((sub.json && sub.json.data && sub.json.data.id) || '');
    await whole('e setup', 'main', folder, 'target.bin', U, {});
    const target = (await list(folder)).find((f) => f.name === 'target.bin');
    const tried = async (key, step, o) => { found.can[key] = answer(await call(step, 'narrow', { quiet: true, ...o })); };
    const patch = (id, attributes) => ({ method: 'PATCH', url: api(`files/${id}`), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes, type: 'files' } }) });
    await tried('listMyFolders', 'e list My Folders (status only)', { url: api(`files/${root}/files`) + '?page%5Blimit%5D=1' });
    await tried('listFolder', 'e list the trial folder', { url: api(`files/${folder}/files`) });
    await tried('createFolder', 'e make a folder', { method: 'POST', url: api('files'), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { parent_id: folder, name: 'made-by-narrow' }, type: 'files' } }) });
    if (target) {
      await tried('readInfo', 'e read a file’s info', { url: api(`files/${target.id}`) });
      await tried('download', 'e download a file', { url: `${t.download}/v1/workdrive/download/${target.id}`, headers: { Accept: '*/*' } });
      await tried('shareLink', 'e make a link to a file', { method: 'POST', url: api('links'), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { resource_id: target.id, link_name: 'greenroom-trial', request_user_data: false, allow_download: false, role_id: '6' }, type: 'links' } }) });
      if (inside) await tried('shareFolder', 'e make a link to a folder', { method: 'POST', url: api('links'), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { resource_id: inside, link_name: 'greenroom-trial', request_user_data: false, allow_download: false, role_id: '6' }, type: 'links' } }) });
      await tried('rename', 'e rename a file', patch(target.id, { name: 'renamed.bin' }));
      if (inside) {
        await tried('copy', 'e copy a file', { method: 'POST', url: api(`files/${inside}/copy`), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { resource_id: target.id }, type: 'files' } }) });
        await tried('move', 'e move a file', patch(target.id, { parent_id: inside }));
      }
      await tried('trash', 'e trash a file', patch(target.id, { status: '51' }));
    } else note('e', 'skipped: the file to try on was not made');

    // f. Cross-origin, for the record (the laptop's program is not a browser).
    stopped();
    const pre = await send({ method: 'OPTIONS', url: `${t.upload}/workdrive-api/v1/stream/upload`, headers: { Origin: origin, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'authorization,upload-id,content-range,x-streammode' }, signal });
    record({ step: 'f preflight of the upload address', status: pre.status, code: pre.code || '', ms: pre.ms, facts: { allowsAnyOrigin: pre.headers['access-control-allow-origin'] === '*', allowsOurOrigin: pre.headers['access-control-allow-origin'] === origin } });

    // g. After the wait: the same token first, then a new one.
    if (late) {
      note('g', 'waiting until 70 minutes after chunk 1. Leave this page open.');
      while (clock() - late.at < waitMs) { await sleep(Math.min(30000, waitMs - (clock() - late.at))); stopped(); }
      const before = await chunk('g chunk 2 with the old token', late.token, late.s, 'g.bin', size, cs, 2 * cs);
      await renewNarrow('g fresh narrow token');
      const after = await rest('g next chunk with a new token', 'narrow', late.s, 'g.bin', ok(before) ? 2 * cs : cs);
      await progress('g progress', 'main', late.s.id);
      const done = await commit('g commit', 'main', late.s, 'g.bin');
      found.resume = ok(after) && ok(done) && await check('d after the wait', 'g.bin', size, { download: false });
      found.oldTokenStillWorked = ok(before);
    }
  }

  try {
    const root = await prepare();
    if (folder) await steps(root); else if (root) note('setup', 'the trial folder could not be made: if one appeared in My Folders, delete it yourself');
  } catch (e) {
    if (e instanceof Stopped) note('stop', 'stopped');
    else {
      record({ step: 'run', what: 'ended early', code: T.codeOf({ code: e && e.code }) });
      console.error('upload trial ended early', e && e.code ? String(e.code) : e && e.name);
    }
  } finally {
    // Only the folder this run made, only to the trash.
    if (folder) {
      let r = { status: 0 };
      try { r = await call('clean up', 'main', { method: 'PATCH', url: api(`files/${folder}`), headers: PATCH_TYPE, body: JSON.stringify({ data: { attributes: { status: '51' }, type: 'files' } }), label: 'move the trial folder to the trash', cleanup: true, quiet: true }); } catch (e) { console.error('upload trial: the folder was not trashed'); }
      found.trashed = ok(r);
      note('clean up', ok(r) ? 'the trial folder is in the trash' : 'THE TRIAL FOLDER WAS NOT TRASHED: delete "' + found.folderName + '" from My Folders yourself');
    }
    note('total', 'junk sent and read back', { bytes: spent });
  }
  return found;
}

module.exports = { runTrial };
