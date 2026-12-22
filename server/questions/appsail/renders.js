'use strict';
// Renders (docs/specs/workdrive-sharing.md W169): a finished video the owner or an active editor sends into the package's `renders/`
// folder, straight to WorkDrive with their own token. This module keeps the LibRender rows and the checks; the WorkDrive calls it needs
// come in through `ops` (packages.js owns every WorkDrive call). Pure decisions are in renders-rules.js.
//   POST .../renders                 {name, size, lengthSeconds?, timeMap?, versionId?}              (owner, active editor) -> {id, existing, state, folderId, fileId?, upDone}
//   POST .../renders/<id>/progress   {doneBytes, fileId?}                      (the uploader)         -> {ok, state, percent}
//   POST .../renders/<id>/commit     {fileId, size?, lengthSeconds?}           (the uploader)         -> {ok, state, id, source}   only after WorkDrive holds that file, in renders/, with the declared size
//   POST .../renders/<id>/cancel     {fileId?}                                 (the uploader, the owner) -> {ok, state}   the partial file is trashed only if it is in renders/
//   progress, commit and cancel need edit access now (or the owner)
//   GET  .../renders                                                           (anyone with access)   -> {renders:[...], play, default, sources}   (packages.js: it needs WorkDrive)
// A row that nobody has spoken for in 30 minutes while uploading reads as failed (renders-rules.js STALE_MS) and is saved as failed when seen.
// ops: {rendersFolder(ctx) -> id|'', listFolder(ctx, folderId) -> [{id,name,isFolder,size}] (the caller's own token), trash(ctx, fileId) -> void (best effort), changed(pkg)}
const RR = require('./renders-rules');
const P = require('./packages-rules');
const TM = require('./timemap-rules');
const { makeSessionAccess, normEmail } = require('./session-access');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const ID_RE = /^m?[0-9]{1,24}$/;
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const NOT_READY = err(503, "Greenroom can't take renders yet (the LibRender table is missing on the server).", 'not_ready');

function makeRenders({ ops, copiesOf, writeGate, clock = Date.now }) {
  const rowsOf = (lib, row) => lib.select('LibRender', { session: String(row.id) });
  async function mayWrite({ lib, row, grant }) {
    if (grant.isOwner) return true;
    if (!grant.canEdit) return false;
    return (await makeSessionAccess({ lib }).editFor(row, grant)).state === 'active';
  }
  // The rows with their derived state; one that went stale is saved as failed (so every instance agrees).
  async function fresh(lib, row, now) {
    const rows = await rowsOf(lib, row);
    for (const r of rows) {
      const st = RR.derive(r, now);
      if (st !== r.state) { r.state = st; try { await lib.update('LibRender', r.id, { state: st, up_at: now }); } catch (_) { /* seen again next time */ } }
    }
    return rows;
  }
  // The list the session page and the Mac show. Everyone sees ready ones; the uploader and the owner see their own unfinished ones.
  async function views({ lib, me, row, grant, now = clock() }) {
    return (await fresh(lib, row, now)).filter((r) => RR.visible(r, now, { meId: me.userId, isOwner: grant.isOwner })).sort((a, b) => Number(b.made) - Number(a.made)).map((r) => RR.view(r, now, me.userId));
  }

  // The time map and the version it came from (TM9). Written apart from the row: while the columns do not exist the update is a quiet
  // no-op (libstore), so a render still works, only without a map; a map too long for the column is left to its sidecar.
  async function keepMap(lib, id, p) {
    const patch = {};
    if (p.timeMap) { const text = TM.toColumn(p.timeMap); if (text) patch.timemap = text; }
    if (p.versionId) patch.version_id = p.versionId.slice(0, 64);
    if (!Object.keys(patch).length) return;
    try { await lib.update('LibRender', id, patch); } catch (_) { /* the render is fine without its map */ }
  }

  // The automatic mark (SV8), written on its own like the map: without its columns the video is sent as an ordinary render.
  async function keepAuto(lib, id, auto) {
    if (!auto) return;
    try { await lib.update('LibRender', id, { auto_edit: '1', take_file: auto.takeFile, take_no: auto.takeNo }); } catch (_) { /* an ordinary render then */ }
  }

  // SV8: once an automatic video is ready, the ones it replaces go to the WorkDrive trash. Best effort: what cannot be trashed stays listed
  // and is tried again when the next one is ready. A video a YouTube upload is still reading is left alone.
  async function tidy(ctx, id) {
    const { lib, row, now } = ctx;
    try {
      const rows = await rowsOf(lib, row);
      const made = rows.find((r) => String(r.id) === String(id));
      let busy = new Set();
      try { busy = new Set((await lib.select('YouTubeJob', { session: String(row.id) })).filter((j) => j.state === 'pending' || j.state === 'uploading').map((j) => j.source)); } catch (_) { /* no YouTube table */ }
      const gone = RR.superseded(rows, made, row.play || '', now).filter((old) => !busy.has(RR.sourceOf(old)));
      if (!gone.length) return;
      // As in cancel: only a file WorkDrive shows in this session's own renders/ folder, and never one another ready render plays.
      const pkg = await copiesOf(lib).of(row.id);
      const folder = pkg && await ops.rendersFolder(ctx, pkg);
      if (!folder) return;
      const held = new Set((await ops.listFolder(ctx, folder)).filter((c) => !c.isFolder).map((c) => c.id));
      for (const old of gone) {
        const file = String(old.file_id || '');
        const shared = rows.some((r) => r.id !== old.id && r.state === 'ready' && String(r.file_id) === file);
        try {
          if (held.has(file) && !shared) await ops.trash(ctx, file);
          await lib.update('LibRender', old.id, { state: 'canceled', up_at: now });
        } catch (_) { /* tried again with the next one */ }
      }
    } catch (_) { /* the new video is in; tidying is extra */ }
  }

  async function create(ctx) {
    const { lib, me, row, body, headers, now } = ctx;
    const g = writeGate(me, headers); if (g) return g;
    if (!(await mayWrite(ctx))) return err(403, 'Only the owner and people who can edit can send a render.');
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'There is no cloud copy to send a render to.', 'no_package');
    const p = RR.parseCreate(body);
    if (p.error) return err(400, p.error);
    const rows = await fresh(lib, row, now);
    const folderOf = async () => { try { return await ops.rendersFolder(ctx, pkg); } catch (_) { return ''; } };
    const same = rows.find((r) => String(r.by_id) === String(me.userId) && r.state === 'uploading' && r.name === p.name && Number(r.size) === p.size);
    if (same) return out(200, { id: same.id, existing: true, state: 'uploading', folderId: await folderOf(), fileId: same.file_id || '', upDone: Number(same.up_done) || 0 });
    const made = await lib.insert('LibRender', { session: String(row.id), file_id: '', name: p.name, size: p.size, length_s: p.lengthSeconds, by_id: String(me.userId), by_name: clean(me.name, 80), by_email: normEmail(me.email), made: now, state: 'uploading', up_done: 0, up_at: now });
    if (made.stored === 'memory') { await lib.remove('LibRender', made.id); return NOT_READY; }
    await keepMap(lib, made.id, p);
    await keepAuto(lib, made.id, p.auto);
    return out(200, { id: made.id, existing: false, state: 'uploading', folderId: await folderOf(), fileId: '', upDone: 0 });
  }

  const mineOrOwner = (r, ctx, ownerToo) => String(r.by_id) === String(ctx.me.userId) || (ownerToo && ctx.grant.isOwner);
  async function event(ev, ctx, rid) {
    const { lib, me, row, grant, body, headers, now } = ctx;
    const g = writeGate(me, headers); if (g) return g;
    if (!ID_RE.test(rid)) return err(404, 'not found');
    const r = (await lib.select('LibRender', { id: rid }))[0];
    if (!r || String(r.session) !== String(row.id)) return err(404, 'not found');
    if (!mineOrOwner(r, ctx, ev === 'cancel')) return err(403, 'Only the person who sent this render can do that.');
    if (!grant.isOwner && !grant.canEdit) return err(403, 'You can no longer edit this session.');   // having started it is not enough
    const b = body && typeof body === 'object' ? body : {};
    const fileId = typeof b.fileId === 'string' && P.isFolderId(b.fileId) ? b.fileId : '';
    const st = RR.derive(r, now);
    if (ev === 'commit' && st === 'ready') return out(200, { ok: true, state: 'ready', id: r.id, source: RR.sourceOf(r) });
    if (st === 'failed' && ev !== 'cancel') {
      if (r.state !== 'failed') { try { await lib.update('LibRender', r.id, { state: 'failed', up_at: now }); } catch (_) { /* seen again next time */ } }
      return err(409, 'That upload timed out. Send the render again.', 'stale');
    }
    let patch;
    if (ev === 'commit') {
      if (!fileId) return err(400, 'Say which WorkDrive file the render is.');
      if (b.size !== undefined && Math.floor(Number(b.size)) !== Number(r.size)) return err(409, 'That is not the size this render was announced with.', 'size_mismatch');
      const pkg = await copiesOf(lib).live(row.id);
      if (!pkg) return err(404, 'There is no cloud copy to send a render to.', 'no_package');
      if ((await rowsOf(lib, row)).some((x) => x.id !== r.id && x.state === 'ready' && String(x.file_id) === fileId)) return err(409, 'That file is already another render.', 'duplicate');
      const folder = await ops.rendersFolder(ctx, pkg);
      if (!folder) return err(502, 'Zoho WorkDrive did not answer. Try again.');
      const f = (await ops.listFolder(ctx, folder)).find((c) => !c.isFolder && c.id === fileId);
      if (!f) return err(409, 'The render is not in the renders folder in WorkDrive.', 'verify_failed');
      if (f.size !== Number(r.size)) return err(409, 'WorkDrive does not hold the whole render yet.', 'verify_failed');
      const lengthSeconds = Math.max(0, Math.floor(Number(b.lengthSeconds) || 0));
      patch = RR.apply(r, 'commit', now, { fileId, lengthSeconds });
    } else patch = RR.apply(r, ev, now, { doneBytes: b.doneBytes, fileId });
    if (!patch.ok) return err(409, 'That render cannot do that right now.', 'illegal_transition');
    if (ev === 'cancel') {
      // Only a file WorkDrive shows in this session's own renders/ folder, and never another render's: a file id is never taken on trust.
      // The Mac may not have said which file: then the one with this render's name. WorkDrive cannot be read: nothing is trashed.
      const target = r.file_id || fileId;
      const pkg = await copiesOf(lib).of(row.id);
      if (pkg) {
        try {
          const others = new Set((await rowsOf(lib, row)).filter((x) => x.id !== r.id).map((x) => String(x.file_id)));
          const folder = await ops.rendersFolder(ctx, pkg);
          const f = folder && (await ops.listFolder(ctx, folder)).find((c) => !c.isFolder && !others.has(c.id) && (target ? c.id === target : c.name === r.name));
          if (f) await ops.trash(ctx, f.id);
        } catch (_) { /* best effort: the partial file may stay in WorkDrive */ }
      }
    }
    if (Object.keys(patch.patch).length) await lib.update('LibRender', r.id, patch.patch);
    if (ev === 'commit') await keepMap(lib, r.id, RR.parseCreate({ name: r.name || 'x.mp4', size: 1, timeMap: b.timeMap, versionId: b.versionId }));
    if (ev === 'commit') {
      await keepAuto(lib, r.id, RR.parseAuto(b));
      await tidy(ctx, r.id);
      const pkg = await copiesOf(lib).of(row.id);
      if (pkg) { await lib.update('LibPackage', pkg.id, { updated: now }); ops.changed(pkg); }
    }
    const next = { ...r, ...patch.patch };
    return out(200, { ok: true, state: RR.derive(next, now), id: r.id, percent: RR.percentOf(next), ...(ev === 'commit' ? { source: RR.sourceOf(r) } : {}) });
  }

  // parts = what follows ".../renders"
  async function handle(method, parts, ctx) {
    if (parts.length === 0) return method === 'POST' ? await create(ctx) : err(405, 'method not allowed');
    if (parts.length === 2 && ['progress', 'commit', 'cancel'].includes(parts[1])) return method === 'POST' ? await event(parts[1], ctx, parts[0]) : err(405, 'method not allowed');
    return err(404, 'not found');
  }
  return { handle, views, fresh };
}

module.exports = { makeRenders };
