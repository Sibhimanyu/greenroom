'use strict';
// WorkDrive as Lab's own files use it: whether somebody has connected it, their token, and the calls on files and folders. Greenroom's
// workdrive.js (borrowed, ../build.sh) keeps the connection; nothing else of Lab reads its table or writes an address of WorkDrive's
// files API. Not here: the create-only consent and its passes (upload-permission.js, upload-grant.js). Never log a token, an id or a name.
const R = require('./packages-rules');

const LINKS = 'WorkDriveLink';
const PAGE = 50;

// ---- the connection. `lib`: lib or a lab store's lib.
const linkOf = async (lib, userId) => (userId ? (await lib.select(LINKS, { user_id: String(userId) }))[0] || null : null);
const connected = async (lib, userId) => !!(await linkOf(lib, userId));
const connectedByEmail = async (lib, email) => (await lib.select(LINKS, { email })).length > 0;

// -> {t: {accessToken, api, download}} | {problem: 'host_workdrive' (they have to connect again) | 'unavailable'}
async function tokenOf(workdrive, owner, req) {
  try { return { t: await workdrive.tokenFor(owner, req) }; } catch (e) {
    return { problem: e && (e.code === 'not_connected' || e.code === 'reconnect') ? 'host_workdrive' : 'unavailable' };
  }
}

// ---- the calls
const api = (t, path) => `${t.api}/workdrive/api/v1/${path}`;
const downloadUrl = (t, id) => `${t.download}/v1/workdrive/download/${id}`;

// Everything in a folder. `get(url)` -> the answer's JSON, or throws: a listing that cannot be read is never an empty folder.
async function children(t, folder, get) {
  const all = [];
  for (let offset = 0; offset < 5000; offset += PAGE) {
    const page = R.parseChildren(await get(api(t, `files/${folder}/files?page%5Blimit%5D=${PAGE}&page%5Boffset%5D=${offset}`)));
    all.push(...page);
    if (page.length < PAGE) break;
  }
  return all;
}

// One small file, sent whole. `replace`: a new version of the file of that name. `edge` must be unlike anything in the text.
function uploadOf(t, parent, name, text, { replace, edge }) {
  const body = Buffer.concat([
    Buffer.from(`--${edge}\r\nContent-Disposition: form-data; name="parent_id"\r\n\r\n${parent}\r\n--${edge}\r\nContent-Disposition: form-data; name="override-name-exist"\r\n\r\n${!!replace}\r\n--${edge}\r\nContent-Disposition: form-data; name="content"; filename="${name}"\r\nContent-Type: application/octet-stream\r\n\r\n`),
    Buffer.from(text, 'utf8'), Buffer.from(`\r\n--${edge}--\r\n`)]);
  return { url: api(t, 'upload'), body, headers: { 'Content-Type': 'multipart/form-data; boundary=' + edge } };
}

// The folders of one person. `must(method, url, {json?, headers?, body?})` -> {json}, or throws when WorkDrive did not do it. `fail()` throws.
function foldersOf(t, must, fail) {
  const list = (folder) => children(t, folder, async (url) => (await must('GET', url)).json);
  const patch = (id, attributes) => must('PATCH', api(t, `files/${id}`), { json: { attributes, type: 'files' } });
  const make = async (parent, name) => {
    const made = await must('POST', api(t, 'files'), { json: { attributes: { parent_id: parent, name }, type: 'files' } });
    return String((made.json && made.json.data && made.json.data.id) || '') || fail();
  };
  // The folder of that name, made when it is not there.
  async function folder(parent, name) {
    const have = (await list(parent)).find((c) => c.isFolder && c.name === name);
    return have ? have.id : make(parent, name);
  }
  // My Folders.
  async function home() {
    const me = (await must('GET', api(t, 'users/me'))).json;
    const d = me && me.data;
    const space = d && d.attributes && d.attributes.preferred_org_info && d.attributes.preferred_org_info.privatespace_id;
    if (space) return String(space);
    const r = (await must('GET', api(t, `users/${d && d.id}/privatespace`))).json;
    return String((r && r.data && (Array.isArray(r.data) ? r.data[0] && r.data[0].id : r.data.id)) || '') || fail();
  }
  const trash = (id) => patch(id, { status: '51' });
  return { list, patch, make, folder, home, trash };
}

module.exports = { linkOf, connected, connectedByEmail, tokenOf, api, downloadUrl, children, uploadOf, foldersOf };
