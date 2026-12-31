'use strict';
// Section clips (docs/specs/sections.md SC17 to SC19): the part-only video of one section. The owner's Mac, or an active editor's, cuts a passthrough
// clip and sends it into the package's `sections/` folder straight to WorkDrive with its own token. This module keeps the LibSectionClip rows and the
// checks; the WorkDrive calls come in through `ops` (packages.js owns every WorkDrive call). Modelled on renders.js. Pure decisions: section-rules.js.
//   GET  .../sections/clips[?wanted=1]            (owner, Can edit) -> {clips:[C], wanted?:[W]}
//   POST .../sections/clips                       {section, startMs, endMs, name, size, lengthMs?} (owner, active editor) -> {id, existing, state, folderId, fileId, upDone}
//   POST .../sections/clips/<id>/progress         {doneBytes, fileId?}  (the uploader) -> {ok, state, percent}
//   POST .../sections/clips/<id>/commit           {fileId, size?, clipStartMs, lengthMs?} (the uploader) -> {ok, state, id, source}   only after WorkDrive holds that file in sections/
//   POST .../sections/clips/<id>/cancel           {fileId?} (the uploader, the owner) -> {ok, state}
// ctx: {lib, me, row, grant, body, headers, query, now, resolve() -> the resolved sections}
// ops: {sectionsFolder(ctx, pkg) -> id|'', listFolder(ctx, folderId) -> [{id,name,isFolder,size}], trash(ctx, fileId), changed(pkg)}
const SR = require('./section-rules');
const P = require('./packages-rules');
const { makeSessionAccess } = require('./session-access');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const ID_RE = /^m?[0-9]{1,24}$/;
const NOT_READY = err(503, "Greenroom can't take section clips yet (the LibSectionClip table is missing on the server).", 'not_ready');

function makeSectionClips({ ops, copiesOf, writeGate, clock = Date.now }) {
  const rowsOf = (lib, row) => lib.select('LibSectionClip', { session: String(row.id) });
  async function mayWrite({ lib, row, grant }) {
    if (grant.isOwner) return true;
    if (!grant.canEdit) return false;
    return (await makeSessionAccess({ lib }).editFor(row, grant)).state === 'active';
  }
  async function fresh(lib, row, now) {
    const rows = await rowsOf(lib, row);
    for (const r of rows) {
      const st = SR.clipDerive(r, now);
      if (st !== r.state) { r.state = st; try { await lib.update('LibSectionClip', r.id, { state: st, updated: now }); } catch (_) { /* seen again next time */ } }
    }
    return rows;
  }
  const nextNumber = (rows, sid) => 1 + rows.filter((r) => String(r.section) === sid).reduce((m, r) => Math.max(m, Number((/-(\d{1,4})\.[a-z0-9]+$/i.exec(String(r.name)) || [])[1]) || 0), 0);

  async function list(ctx) {
    const { lib, me, row, grant, query, now } = ctx;
    if (!grant.canEdit) return err(403, 'Only the owner and people who can edit can see section clips.');
    const sections = await ctx.resolve();
    const rows = await fresh(lib, row, now);
    const clips = rows.filter((r) => SR.clipDerive(r, now) !== 'canceled').sort((a, b) => Number(b.made) - Number(a.made)).map((r) => SR.clipView(r, sections.find((s) => s.id === String(r.section)) || null, now, me.userId));
    const body = { clips };
    if (query && (query.wanted === '1' || query.wanted === 1 || query.wanted === true)) {
      const want = new Set();
      for (const a of await lib.select('LibAccess', { session: String(row.id) })) {
        if (a.role !== 'invited') continue;
        const sc = SR.scopeOfRow(a);
        if (SR.isScoped(sc) && sc.video === 'part') for (const id of sc.sections) want.add(id);
      }
      body.wanted = sections.filter((s) => want.has(s.id) && s.endMs !== null && !SR.freshReady(rows, s, now) && !SR.freshOngoing(rows, s, now))
        .map((s) => ({ section: s.id, name: s.name, takeNo: s.takeNo, startMs: s.startMs, endMs: s.endMs, fileName: SR.clipName(s.id, nextNumber(rows, s.id)) }));
    }
    return out(200, body);
  }

  async function create(ctx) {
    const { lib, me, row, body, headers, now } = ctx;
    const g = writeGate(me, headers); if (g) return g;
    if (!(await mayWrite(ctx))) return err(403, 'Only the owner and people who can edit can send a section clip.');
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'There is no cloud copy to send a clip to.', 'no_package');
    const p = SR.parseClipCreate(body);
    if (p.error) return err(400, p.error);
    const cur = (await ctx.resolve()).find((s) => s.id === p.section);
    if (!cur) return err(404, 'section not found');
    if (cur.endMs === null) return err(409, 'That section has no end yet.', 'open_section');
    if (cur.startMs !== p.startMs || cur.endMs !== p.endMs) return err(409, 'That section has changed. Cut it again.', 'stale_section');
    const rows = await fresh(lib, row, now);
    const folderOf = async () => { try { return await ops.sectionsFolder(ctx, pkg); } catch (_) { return ''; } };
    const same = rows.find((r) => String(r.by_user) === String(me.userId) && r.state === 'uploading' && SR.clipFresh(r, cur) && r.name === p.name && Number(r.size) === p.size);
    if (same) return out(200, { id: same.id, existing: true, state: 'uploading', folderId: await folderOf(), fileId: same.file_id || '', upDone: Number(same.done_bytes) || 0 });
    const made = await lib.insert('LibSectionClip', { session: String(row.id), section: p.section, take_no: cur.takeNo, start_ms: p.startMs, end_ms: p.endMs, clip_start_ms: 0, folder_id: '', file_id: '', name: p.name, size: p.size, length_ms: p.lengthMs, state: 'uploading', by_user: String(me.userId), by_name: String(me.name || '').slice(0, 80), made: now, updated: now, done_bytes: 0 });
    if (made.stored === 'memory') { await lib.remove('LibSectionClip', made.id); return NOT_READY; }
    return out(200, { id: made.id, existing: false, state: 'uploading', folderId: await folderOf(), fileId: '', upDone: 0 });
  }

  async function event(ev, ctx, cid) {
    const { lib, me, row, grant, body, headers, now } = ctx;
    const g = writeGate(me, headers); if (g) return g;
    if (!ID_RE.test(cid)) return err(404, 'not found');
    const r = (await lib.select('LibSectionClip', { id: cid }))[0];
    if (!r || String(r.session) !== String(row.id)) return err(404, 'not found');
    const mine = String(r.by_user) === String(me.userId);
    if (!mine && !(ev === 'cancel' && grant.isOwner)) return err(403, 'Only the person who sent this clip can do that.');
    if (!grant.isOwner && !grant.canEdit) return err(403, 'You can no longer edit this session.');
    const b = body && typeof body === 'object' ? body : {};
    const fileId = typeof b.fileId === 'string' && P.isFolderId(b.fileId) ? b.fileId : '';
    const st = SR.clipDerive(r, now);
    if (ev === 'commit' && st === 'ready') return out(200, { ok: true, state: 'ready', id: r.id, source: SR.sectionSource(String(r.section)) });
    if (st === 'failed' && ev !== 'cancel') {
      if (r.state !== 'failed') { try { await lib.update('LibSectionClip', r.id, { state: 'failed', updated: now }); } catch (_) { /* seen again next time */ } }
      return err(409, 'That upload timed out. Send the clip again.', 'stale');
    }
    let patch;
    if (ev === 'commit') {
      if (!fileId) return err(400, 'Say which WorkDrive file the clip is.');
      if (b.size !== undefined && Math.floor(Number(b.size)) !== Number(r.size)) return err(409, 'That is not the size this clip was announced with.', 'size_mismatch');
      const lead = Number(r.start_ms) - Number(b.clipStartMs);
      if (!Number.isFinite(lead) || b.clipStartMs < 0 || lead < 0 || lead > SR.CLIP_LEAD_MAX_MS) return err(400, 'Say where the clip really begins (clipStartMs).');
      const pkg = await copiesOf(lib).live(row.id);
      if (!pkg) return err(404, 'There is no cloud copy to send a clip to.', 'no_package');
      if ((await rowsOf(lib, row)).some((x) => x.id !== r.id && x.state === 'ready' && String(x.file_id) === fileId)) return err(409, 'That file is already another clip.', 'duplicate');
      const folder = await ops.sectionsFolder(ctx, pkg);
      if (!folder) return err(502, 'Zoho WorkDrive did not answer. Try again.');
      const f = (await ops.listFolder(ctx, folder)).find((c) => !c.isFolder && c.id === fileId);
      if (!f) return err(409, 'The clip is not in the sections folder in WorkDrive.', 'verify_failed');
      if (f.size !== Number(r.size)) return err(409, 'WorkDrive does not hold the whole clip yet.', 'verify_failed');
      patch = SR.clipApply(r, 'commit', now, { fileId, clipStartMs: Math.floor(b.clipStartMs), lengthMs: Math.max(0, Math.floor(Number(b.lengthMs) || 0)) });
      if (patch.ok) patch.patch.folder_id = String(folder);
    } else patch = SR.clipApply(r, ev, now, { doneBytes: b.doneBytes, fileId });
    if (!patch.ok) return err(409, 'That clip cannot do that right now.', 'illegal_transition');
    if (ev === 'cancel') {
      const target = r.file_id || fileId;
      const pkg = target ? await copiesOf(lib).of(row.id) : null;
      if (pkg) {   // only a file WorkDrive shows in this session's sections/ folder, and never another clip's; unreadable: nothing is trashed
        try {
          const others = new Set((await rowsOf(lib, row)).filter((x) => x.id !== r.id).map((x) => String(x.file_id)));
          const folder = await ops.sectionsFolder(ctx, pkg);
          if (folder && !others.has(target) && (await ops.listFolder(ctx, folder)).some((c) => !c.isFolder && c.id === target)) await ops.trash(ctx, target);
        } catch (_) { /* best effort: the partial file may stay in WorkDrive */ }
      }
    }
    if (Object.keys(patch.patch).length) await lib.update('LibSectionClip', r.id, patch.patch);
    if (ev === 'commit') { const pkg = await copiesOf(lib).of(row.id); if (pkg) { await lib.update('LibPackage', pkg.id, { updated: now }); ops.changed(pkg); } }
    const next = { ...r, ...patch.patch };
    return out(200, { ok: true, state: SR.clipDerive(next, now), id: r.id, percent: SR.clipPercent(next), ...(ev === 'commit' ? { source: SR.sectionSource(String(r.section)) } : {}) });
  }

  // parts = what follows ".../sections/clips"
  async function handle(method, parts, ctx) {
    if (parts.length === 0) return method === 'GET' ? await list(ctx) : method === 'POST' ? await create(ctx) : err(405, 'method not allowed');
    if (parts.length === 2 && ['progress', 'commit', 'cancel'].includes(parts[1])) return method === 'POST' ? await event(parts[1], ctx, parts[0]) : err(405, 'method not allowed');
    return err(404, 'not found');
  }
  return { handle, fresh };
}

module.exports = { makeSectionClips };
