'use strict';
// Looks whether a recording's video is still in WorkDrive and on YouTube, when somebody opens it (gone-rules.js has the decisions
// and where the answer is kept). Nothing is ever changed in WorkDrive or on YouTube, and nothing is uploaded.
//   owner(row, req)      -> the OWNER's WorkDrive token, or throws (only theirs: another person's 404 may only mean "not yours")
//   info(t, id)          -> {status, json} of GET files/<id>
//   list(t, folderId)    -> a fresh listing of the whole folder
//   read(t, fileId)      -> its text
const G = require('./gone-rules');
const PS = require('./package-state');
const { makeCloudCopies } = require('./cloud-copies');

const KEEP_MS = 60 * 1000;         // an answer is remembered this long
const WAIT_MS = 6000;              // opening a recording never waits longer on WorkDrive or YouTube
const MAX_RECHECK = 5;             // marked rows looked at again while a list is read

function makeGone({ owner, info, list, read, fetch = globalThis.fetch, clock = Date.now }) {
  const kept = new Map();   // key -> {until, gone: true | false | null}

  async function remembered(key, ask) {
    const hit = kept.get(key);
    if (hit && hit.until > clock()) return hit.gone;
    let timer;
    const late = new Promise((done) => { timer = setTimeout(done, WAIT_MS, null); });
    let gone;
    try { gone = await Promise.race([ask().catch(() => null), late]); } finally { clearTimeout(timer); }
    if (kept.size > 2000) kept.clear();
    kept.set(key, { until: clock() + KEEP_MS, gone });
    return gone;
  }

  async function askCloud(row, pkg, req) {
    const t = await owner(row, req);
    if (pkg.dc && t.dc && pkg.dc !== t.dc) return null;   // the owner connected another account elsewhere: its 404 says nothing
    const a = await info(t, pkg.folder_id);
    const folder = G.itemState(a.status, a.json);
    if (folder !== 'there') return folder === 'gone' ? true : null;
    if (!G.mayLoseVideo(pkg, clock())) return false;
    const files = await list(t, pkg.folder_id);
    if (G.playable(files)) return false;
    const manifest = files.find((f) => f.path === PS.MANIFEST_NAME);
    if (manifest && G.manifestHadVideo(await read(t, manifest.id)) !== true) return false;
    return true;
  }
  // true gone, false there, null not known (or nothing to ask about: no live copy, or one being uploaded).
  async function cloud({ lib, row, req }) {
    const copies = makeCloudCopies({ lib });
    const pkg = await copies.live(row.id);
    if (!pkg || !pkg.folder_id || G.uploadingInPlace(pkg)) return null;
    const gone = await remembered(`w|${pkg.id}|${pkg.folder_id}|${pkg.committed}`, () => askCloud(row, pkg, req));
    if (gone === null) return null;
    try {
      const now = await copies.of(row.id);   // an upload may have begun while we asked
      if (now && now.folder_id === pkg.folder_id && !G.uploadingInPlace(now) && PS.isGone(now) !== gone) {
        await lib.update('LibPackage', now.id, { up_done: gone ? -1 : PS.stored(now) === 'uploading' ? 0 : Number(now.up_total) || 0 });
      }
    } catch (e) { console.error('gone mark not saved', e && e.message ? e.message : String(e)); }
    return gone;
  }

  async function askYoutube(lib, row) {
    const res = await fetch(G.youtubeAsk(row.youtube_id), { method: 'GET', headers: { Accept: 'application/json' }, signal: AbortSignal.timeout(WAIT_MS) });
    const state = G.youtubeState(res.status);
    if (state !== 'gone') return state === 'there' ? false : null;
    const jobs = await lib.select('YouTubeJob', { session: String(row.id), state: 'done' });   // still being processed is not gone
    return jobs.some((j) => j.video_id === row.youtube_id && clock() - (Number(j.updated) || 0) < G.PROCESSING_MS) ? null : true;
  }
  // As cloud(). `row` is changed in place too, so the answer being built from it says the same.
  async function youtube({ lib, row }) {
    if (!/^[A-Za-z0-9_-]{6,20}$/.test(row.youtube_id || '')) return null;
    const gone = await remembered(`y|${row.id}|${row.youtube_id}`, () => askYoutube(lib, row));
    if (gone === null || gone === G.youtubeGone(row)) return gone;
    const timeline = G.timelineWith(row.timeline || '', gone ? row.youtube_id : '');
    if (timeline === null) return gone;
    try { await lib.update('LibSession', row.id, { timeline }); row.timeline = timeline; } catch (e) { console.error('gone mark not saved', e && e.message ? e.message : String(e)); }
    return gone;
  }

  const check = async ({ lib, row, req }) => {
    const [c, y] = await Promise.all([cloud({ lib, row, req }).catch(() => null), youtube({ lib, row }).catch(() => null)]);
    return { cloud: c, youtube: y };
  };
  // For a list: only the rows already marked are looked at again (so a restore shows by itself); no other recording is asked about.
  // `entries`: [{out: the object the answer carries (out.cloud, out.youtubeGone), row: () => its LibSession row}]
  async function recheck({ lib, req, entries }) {
    const marked = entries.filter((e) => (e.out.cloud && e.out.cloud.gone) || e.out.youtubeGone).slice(0, MAX_RECHECK);
    await Promise.all(marked.map(async (e) => {
      const row = await e.row();
      if (!row) return;
      if (e.out.cloud && e.out.cloud.gone && (await cloud({ lib, row, req }).catch(() => null)) === false) delete e.out.cloud.gone;
      if (e.out.youtubeGone && (await youtube({ lib, row }).catch(() => null)) === false) delete e.out.youtubeGone;
    }));
  }
  return { check, recheck };
}

module.exports = { makeGone, KEEP_MS, WAIT_MS, MAX_RECHECK };
