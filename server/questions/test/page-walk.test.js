'use strict';
// Night 2, round 12: the web pages walked at random, against a pretend service, peer and clock, with answers held back
// and given late. A failure prints its seed and steps; WALK_SEED=<n> walks that one alone, WALKS=<n> walks more.
const test = require('node:test');
const assert = require('node:assert');
const { random } = require('./fake-web');

const WORLDS = { guest: require('./guest-world'), presenter: require('./presenter-world') };

// A promise nobody caught is a thrown error of the walk it happened in.
async function walk(kind, seed, steps, title) {
  const theirs = process.listeners('unhandledRejection');
  let errors = [];
  process.removeAllListeners('unhandledRejection');
  process.on('unhandledRejection', (e) => errors.push(e));
  try { return await walkOne(kind, seed, steps, title, (w) => { w.errors.push(...errors); errors = []; }); }
  finally { process.removeAllListeners('unhandledRejection'); theirs.forEach((f) => process.on('unhandledRejection', f)); }
}
async function walkOne(kind, seed, steps, title, rejected) {
  const K = WORLDS[kind], rnd = random(seed * 7919);
  let p = await K.page(seed, K.options(seed));
  p.w.hold = steps ? 0 : seed % 3 === 0 ? 0 : seed % 3 === 1 ? 0.15 : 0.5;
  const script = steps || K.WAY_IN.filter(() => rnd() > 0.1).concat(Array.from({ length: 40 }, () => K.ANY[Math.floor(rnd() * K.ANY.length)]));
  const done = [];
  let wrong = [];
  for (const op of script) {
    done.push(op);
    if (op === 'reload') p = await p.reload(); else await p.run(op);
    rejected(p.w);
    wrong = p.check();
    if (wrong.length) break;
  }
  if (!wrong.length) { wrong = await p.settle(); rejected(p.w); if (!wrong.length && p.w.errors.length) wrong = p.check(); }
  if (!wrong.length && title && !title.test(p.el('title').textContent)) wrong = ['ended on "' + p.el('title').textContent + '"'];
  return wrong.length ? { seed, hold: p.w.hold, wrong: wrong[0], steps: done.join(' ') } : null;
}

// One of each kind of fault, the shortest walk that shows it.
async function walks(kind, count) {
  const faults = new Map();
  const seeds = process.env.WALK_SEED ? [+process.env.WALK_SEED] : Array.from({ length: count }, (_, i) => i + 1);
  for (const seed of seeds) {
    const f = await walk(kind, seed);
    if (!f) continue;
    const key = f.wrong.split('\n')[0].replace(/\d+/g, '#').replace(/"[^"]*"/, '');
    const had = faults.get(key);
    if (!had || f.steps.length < had.steps.length) faults.set(key, Object.assign(f, { count: (had ? had.count : 0) + 1 })); else had.count += 1;
  }
  return [...faults.values()].map((f) => `seed ${f.seed} (${f.count} walks): ${f.wrong}\n    steps: ${f.steps}`);
}

for (const kind of Object.keys(WORLDS)) {
  test(kind + ' page: walks at random', async () => {
    const found = await walks(kind, +process.env.WALKS || WORLDS[kind].walks);
    assert.deepStrictEqual(found, [], '\n' + found.join('\n'));
  });
}
// The walks that found a fault, cut to the steps that show it.
const IN = 'join channel answer allowed wait roomSays';
const FOUND = {
  guest: {
    'left while the screen is being sent': IN + ' slow share give:picker leave releaseAll',
    'a screen picked after leaving and joining again': IN + ' slow share leave fast again channel give:picker',
    'the screen is said to be shared as soon as it is captured': IN + ' slow share give:picker',
    'one capture however often Share is pressed': IN + ' slow share share releaseAll',
    'the call\u2019s address answered after Stop waiting': 'join channel slow full long give:GET cancel releaseAll',
    'let in for a try that has been given up': ['join channel slow allowedChan cancel give:GET fast join releaseAll', /Waiting/],
    'a word read after the end': ['join channel nocall slow long byeChan give:GET releaseAll', /closed|open again/],
    'closed while the offer is being made': 'slow join give:GET give:POST bye give:GET long give:GET releaseAll',
    'typed words through a lost connection': IN + ' type lost wait again channel allowed wait',
    'a refusal answered after leaving asks for nothing more': IN + ' leave refuse slow again give:GET give:GET give:POST channel byeChan give:gUM releaseAll',
    'a bye refused for now is sent again': IN + ' e503 leave wait',
  },
  presenter: {
    'no screen is held when asking to join fails': 'name e429 share wait',
    'no screen is held when another presenter takes over': 'name share wait allow wait answer caps wait takeover long',
  },
};
for (const [kind, scripts] of Object.entries(FOUND)) {
  for (const [name, script] of Object.entries(scripts)) {
    const [steps, title] = [].concat(script);
    test(kind + ' page: ' + name, async () => {
      const f = await walk(kind, 1, steps.split(' '), title);   // seed 1, nothing held back unless a step says `slow`
      assert.strictEqual(f, null, f && f.wrong + '\n    seed 1, steps: ' + f.steps);
    });
  }
}

test('guest page: Share works after joining again, with the first picker still up', async () => {
  const p = await WORLDS.guest.page(1, {});
  for (const op of (IN + ' slow share leave fast again give:picker_none channel allowed wait share').split(' ')) await p.run(op);
  assert.strictEqual(p.w.live().filter((x) => x.what === 'screen').length, 1);
  assert.deepStrictEqual(p.check(), []);
});
