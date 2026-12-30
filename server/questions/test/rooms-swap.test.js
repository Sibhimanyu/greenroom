'use strict';
// scripts/rooms-dev-swap.sh against a made-up repository, with npm, curl and the deploy script stubbed. Nothing leaves
// this Mac and nothing is deployed.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');

const SCRIPT = path.join(__dirname, '../../../scripts/rooms-dev-swap.sh');
const skip = !fs.existsSync(SCRIPT);   // the clean export `back` makes has this test but may not have the script

function repo() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'swap-'));
  const write = (file, text, mode) => { fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true }); fs.writeFileSync(path.join(root, file), text, { mode }); };
  const env = { ...process.env, PATH: path.join(root, 'bin') + ':' + process.env.PATH, APPSAIL_DEV_ENV: path.join(root, 'scripts/appsail-dev.env'), GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_SYSTEM: '/dev/null' };
  const git = (...args) => execFileSync('git', ['-C', root, '-c', 'user.name=t', '-c', 'user.email=t@t', ...args], { env, encoding: 'utf8' }).trim();
  const commit = (message) => { git('add', '-A'); git('commit', '-qm', message); return git('rev-parse', 'HEAD'); };
  write('.gitignore', '.build/\nbin/\nscripts/appsail-dev.env\n.catalystrc\nlog\n');
  write('scripts/rooms-dev-swap.sh', fs.readFileSync(SCRIPT, 'utf8'), 0o755);
  write('scripts/appsail-env-check.sh', fs.readFileSync(path.join(__dirname, '../../../scripts/appsail-env-check.sh'), 'utf8'), 0o755);
  // The stub deploy says what tree it was run from, and "serves" that tree's site.
  write('scripts/appsail-deploy-dev.sh', '#!/bin/bash\nR="$(cd "$(dirname "$0")/.." && pwd)"\necho "deploy $R $*" >> "' + root + '/log"\nrm -rf "' + root + '/.build/served"; mkdir -p "' + root + '/.build"; cp -R "$R/server/short-link/site" "' + root + '/.build/served"\n', 0o755);
  write('server/questions/appsail/package.json', '{}');
  write('server/short-link/site/shared/api.js', 'old');
  write('bin/npm', '#!/bin/bash\nexit ${NPM_FAILS:-0}\n', 0o755);
  write('bin/curl', '#!/bin/bash\nurl=""; out=""; while [ $# -gt 0 ]; do case "$1" in http*) url="$1" ;; -o) out="$2"; shift ;; -s) probe=1 ;; esac; shift; done\nf="' + root + '/.build/served/${url#*catalystappsail.in/}"\nif [ -n "$probe" ]; then [ -f "$f" ] && echo -n 200 || echo -n 404; else cat "$f" > "$out"; fi\n', 0o755);
  git('init', '-q');
  const old = commit('old');
  // Development serves the old pages to begin with.
  write('.build/served/shared/api.js', 'old');
  write('server/short-link/site/room/rules.js', 'ours');
  commit('ours');
  write('server/questions/.catalystrc', '{}');
  write('scripts/appsail-dev.env', 'ZOHO_CLIENT_ID=a\nZOHO_CLIENT_SECRET=b\nWORKDRIVE_TOKEN_KEY=c\nCONNECTIONS_KEY=d\n');
  const run = (args, input, extra = {}) => spawnSync('bash', [path.join(root, 'scripts/rooms-dev-swap.sh'), ...args], { env: { ...env, ...extra }, input, encoding: 'utf8' });
  const log = () => (fs.existsSync(path.join(root, 'log')) ? fs.readFileSync(path.join(root, 'log'), 'utf8') : '');
  const record = path.join(root, '.build/rooms-dev-swap.txt');
  return { root, old, write, git, commit, run, log, record };
}

test('put refuses a dirty tree, a branch that lacks the ref, no env file, failing tests and a no', { skip }, () => {
  const r = repo();
  const refused = (args, input, extra, words) => {
    const got = r.run(args, input, extra);
    assert.notStrictEqual(got.status, 0);
    assert.match(got.stderr, words);
    assert.strictEqual(r.log(), '', 'nothing was deployed');
    assert.ok(!fs.existsSync(r.record));
  };
  r.write('loose.txt', 'x');
  refused(['put', r.old], 'put\n', {}, /not committed/);
  fs.rmSync(path.join(r.root, 'loose.txt'));
  const ahead = r.git('commit-tree', '-m', 'elsewhere', 'HEAD^{tree}', '-p', r.old);
  refused(['put', ahead], 'put\n', {}, /does not contain/);
  refused(['put', r.old], 'put\n', { APPSAIL_DEV_ENV: path.join(r.root, 'none') }, /missing/);
  refused(['put', r.old], 'put\n', { NPM_FAILS: '1' }, /tests fail/);
  refused(['put', r.old], 'no\n', {}, /Nothing was done/);
});

test('put says not to promote and writes down what to put back; back deploys exactly that and checks', { skip }, () => {
  const r = repo();
  const up = r.run(['put', r.old], 'put\n');
  assert.strictEqual(up.status, 0, up.stderr);
  assert.match(up.stdout, /DO NOT PROMOTE DEVELOPMENT TO PRODUCTION/);
  assert.match(fs.readFileSync(r.record, 'utf8'), new RegExp('back=' + r.old));
  // A second put keeps the first thing to put back, whatever it is told.
  assert.strictEqual(r.run(['put', 'HEAD'], 'put\n').status, 0);
  assert.match(fs.readFileSync(r.record, 'utf8'), new RegExp('back=' + r.old));
  const down = r.run(['back'], 'back\n');
  assert.strictEqual(down.status, 0, down.stderr);
  assert.match(r.log().trim().split('\n').at(-1), /rooms-back --from-rooms-swap$/);
  assert.match(r.log().split('\n')[0], /--from-rooms-swap$/);
  assert.ok(!fs.existsSync(path.join(r.root, '.build/served/room')));
  assert.ok(!fs.existsSync(r.record));
  assert.strictEqual(r.git('status', '--porcelain'), '', 'back changes nothing here');
});

test('back keeps the record when the site does not match', { skip }, () => {
  const r = repo();
  r.run(['put', r.old], 'put\n');
  // Serves what was put until `back` has deployed, then something else.
  r.write('bin/curl', '#!/bin/bash\ngrep -q rooms-back "' + r.root + '/log" && other=1\nurl=""; out=""; while [ $# -gt 0 ]; do case "$1" in http*) url="$1" ;; -o) out="$2"; shift ;; -s) probe=1 ;; esac; shift; done\nf="' + r.root + '/.build/served/${url#*catalystappsail.in/}"\nif [ -n "$probe" ]; then [ -f "$f" ] && echo -n 200 || echo -n 404; elif [ -n "$other" ]; then echo other > "$out"; else cat "$f" > "$out"; fi\n', 0o755);
  const down = r.run(['back'], 'back\n');
  assert.notStrictEqual(down.status, 0);
  assert.match(down.stderr, /does not match/);
  assert.ok(fs.existsSync(r.record));
});

test('the everyday deploy script stops on any branch but main when the tree has the rooms server code', { skip }, () => {
  const r = repo();
  r.git('checkout', '-qB', 'work');
  r.write('scripts/real-deploy.sh', fs.readFileSync(path.join(__dirname, '../../../scripts/appsail-deploy-dev.sh'), 'utf8'), 0o755);
  r.write('server/questions/appsail/guests.js', '');
  const got = spawnSync('bash', [path.join(r.root, 'scripts/real-deploy.sh')], { encoding: 'utf8', env: { ...process.env, APPSAIL_DEV_ENV: path.join(r.root, 'none') } });
  assert.notStrictEqual(got.status, 0);
  assert.match(got.stderr, /rooms-dev-swap\.sh put/);
  const flagged = spawnSync('bash', [path.join(r.root, 'scripts/real-deploy.sh'), '--from-rooms-swap'], { encoding: 'utf8', env: { ...process.env, APPSAIL_DEV_ENV: path.join(r.root, 'none') } });
  assert.match(flagged.stderr, /is missing/, 'past the guard, stopped by the missing env file');
  r.git('checkout', '-qB', 'main');
  const onMain = spawnSync('bash', [path.join(r.root, 'scripts/real-deploy.sh')], { encoding: 'utf8', env: { ...process.env, APPSAIL_DEV_ENV: path.join(r.root, 'none') } });
  assert.match(onMain.stderr, /is missing/, 'on main it deploys as before');
});

test('put refuses when Development does not serve what back would put back, and prints what it wrote down', { skip }, () => {
  const r = repo();
  r.write('.build/served/shared/api.js', 'someone else\u2019s');
  const got = r.run(['put', r.old], 'put\n');
  assert.notStrictEqual(got.status, 0);
  assert.match(got.stderr, /does not serve[\s\S]*shared\/api\.js[\s\S]*put <commit>/);
  assert.strictEqual(r.log(), '');
  r.write('.build/served/shared/api.js', 'old');
  r.write('.build/served/room/rules.js', 'there');
  assert.match(r.run(['put', r.old], 'put\n').stderr, /there-already/);
  fs.rmSync(path.join(r.root, '.build/served/room'), { recursive: true });
  const up = r.run(['put', r.old], 'put\n');
  assert.strictEqual(up.status, 0, up.stderr);
  assert.match(up.stdout, new RegExp('Written down.*back=' + r.old));
});

test('put and back stop on a variable the env file lacks, before anything is deployed', { skip }, () => {
  const r = repo();
  r.write('scripts/appsail-dev.env', 'ZOHO_CLIENT_ID=a\n');
  for (const command of [['put', r.old], ['back', r.old]]) {
    const got = r.run(command, `${command[0]}\n`);
    assert.notStrictEqual(got.status, 0);
    assert.match(got.stdout + got.stderr, /needed: CONNECTIONS_KEY[\s\S]*Nothing was deployed/);
  }
  assert.strictEqual(r.log(), '');
});

test('a deploy by somebody else since ours stops both put and back', { skip }, () => {
  const r = repo();
  assert.strictEqual(r.run(['put', r.old], 'put\n').status, 0);
  r.write('.build/served/shared/api.js', 'newer main, deployed from elsewhere');
  const deploys = r.log();
  for (const command of ['put', 'back']) {
    const got = r.run(command === 'put' ? ['put', r.old] : ['back'], `${command}\n`);
    assert.notStrictEqual(got.status, 0);
    assert.match(got.stderr, /someone has deployed since/);
  }
  assert.strictEqual(r.log(), deploys);
});

test('a put whose deploy fails leaves no record', { skip }, () => {
  const r = repo();
  r.write('scripts/appsail-deploy-dev.sh', '#!/bin/bash\nexit 1\n', 0o755);
  r.commit('a deploy that fails');
  const got = r.run(['put', r.old], 'put\n');
  assert.notStrictEqual(got.status, 0);
  assert.match(got.stderr, /the deploy failed/);
  assert.ok(!fs.existsSync(r.record));
});

test('back deploys the whole commit, not a part of it', { skip }, () => {
  const r = repo();
  r.git('checkout', '-q', r.old);
  r.write('project.yml', 'x');
  const base = r.commit('with a file at the top');
  r.write('server/short-link/site/room/rules.js', 'ours');
  r.commit('ours again');
  r.run(['put', base], 'put\n');
  assert.strictEqual(r.run(['back'], 'back\n').status, 0);
  assert.ok(fs.existsSync(path.join(r.root, '.build/tmp/rooms-back/project.yml')));
});

test('a Rooms page whose files are sent under their names counts as what was put, a changed one does not', { skip }, () => {
  const r = repo();
  const real = path.join(__dirname, '../appsail');
  for (const f of ['named.js', 'light-only.js']) r.write('server/questions/appsail/' + f, fs.readFileSync(path.join(real, f), 'utf8'));
  r.write('server/short-link/site/rooms/guard.js', 'guard');
  r.write('server/short-link/site/rooms/look.css', 'a{color:red}');
  r.write('server/short-link/site/rooms/load.js', 'load("/rooms/look.css");');
  r.commit('named');
  assert.strictEqual(r.run(['put', r.old], 'put\n').status, 0);
  const Named = require('../appsail/named.js'), site = path.join(r.root, 'server/short-link/site');
  const sent = String(Named.sent(site, 'rooms/load.js', true).body);
  assert.match(sent, /look\.css\?v=[0-9a-f]{12}/);
  r.write('.build/served/rooms/load.js', sent);
  const again = r.run(['put', r.old], 'put\n');
  assert.strictEqual(again.status, 0, again.stderr);
  r.write('.build/served/rooms/load.js', sent + '// somebody else');
  const other = r.run(['put', r.old], 'put\n');
  assert.notStrictEqual(other.status, 0);
  assert.match(other.stderr, /someone has deployed since/);
});
