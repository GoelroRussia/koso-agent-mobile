// The pure parts of the PC page's control layer: node --test "js_tests/*.mjs"
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { test } from 'node:test';

const { createGestures, createView, textDiff } = createRequire(import.meta.url)(
  '../hermes_plugins/koso_remote_pc/dashboard/controls.js',
);

/** Gestures on a fake clock; `log` holds what would reach the PC. */
function rig({ mode = 'pad', held = false, canPan = true, hits = () => true } = {}) {
  const log = [];
  const timers = new Map();
  let now = 0;
  let next = 1;
  const g = createGestures({
    mode: () => mode,
    held: () => held,
    canPan: () => canPan,
    hits,
    now: () => now,
    later: (fn, ms) => (timers.set(next, { fn, at: now + ms }), next++),
    cancel: (id) => timers.delete(id),
    out: {
      move: (dx, dy) => log.push(['move', Math.sign(dx), Math.sign(dy)]),
      jump: (x, y) => log.push(['jump', x, y]),
      press: (b) => log.push(['press', b]),
      release: (b) => log.push(['release', b]),
      wheel: (dx, dy) => log.push(['wheel', Math.sign(dx), Math.sign(dy)]),
      view: (k) => log.push(['view', k > 1.001 ? 'in' : k < 0.999 ? 'out' : 'pan']),
    },
  });
  const wait = (ms) => {
    const end = now + ms;
    for (;;) {
      const due = [...timers].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
      if (!due) break;
      timers.delete(due[0]);
      now = due[1].at;
      due[1].fn();
    }
    now = end;
  };
  const tap = (x = 100, y = 100) => (g.down(1, x, y), wait(50), g.up(1));
  const kinds = () => log.map((e) => e.join(' '));
  const buttons = () => log.filter((e) => e[0] === 'press' || e[0] === 'release').map((e) => e.join(' '));
  return { g, log, wait, tap, kinds, buttons };
}

test('drag moves the cursor and presses nothing', () => {
  const r = rig();
  r.g.down(1, 100, 100);
  r.g.move(1, 104, 100);
  assert.deepEqual(r.log, []);
  r.g.move(1, 130, 100);
  r.g.move(1, 150, 100);
  r.g.up(1);
  r.wait(1000);
  assert.deepEqual(new Set(r.kinds()), new Set(['move 1 0']));
});

test('tap is one left click where the cursor is', () => {
  const r = rig();
  r.tap();
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['press left', 'release left']);
});

test('double tap is two clicks', () => {
  const r = rig();
  r.tap();
  r.wait(80);
  r.tap();
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['press left', 'release left', 'press left', 'release left']);
});

test('hold is one right click, and moving on afterwards does nothing', () => {
  const r = rig();
  r.g.down(1, 100, 100);
  r.wait(600);
  r.g.move(1, 200, 200);
  r.g.up(1);
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['press right', 'release right']);
});

test('tap, then hold and drag, is a single drag', () => {
  const r = rig();
  r.tap();
  r.wait(80);
  r.g.down(1, 102, 100);
  r.wait(300);
  r.g.move(1, 140, 100);
  r.g.move(1, 180, 100);
  assert.deepEqual(r.buttons(), ['press left']);
  r.g.up(1);
  r.wait(1000);
  assert.deepEqual(r.buttons(), ['press left', 'release left']);
  assert.ok(r.kinds().includes('move 1 0'));
});

test('a cancelled finger releases the drag', () => {
  const r = rig();
  r.tap();
  r.wait(80);
  r.g.down(1, 100, 100);
  r.wait(300);
  r.g.cancel();
  assert.deepEqual(r.buttons(), ['press left', 'release left']);
  r.wait(1000);
  assert.equal(r.buttons().length, 2);
});

test('a second finger during a drag neither zooms nor drops it', () => {
  const r = rig();
  r.tap();
  r.wait(80);
  r.g.down(1, 100, 100);
  r.wait(300);
  r.g.down(2, 300, 300);
  r.g.move(2, 400, 400);
  r.g.move(1, 160, 100);
  assert.deepEqual(r.buttons(), ['press left']);
  assert.ok(!r.kinds().some((k) => k.startsWith('view')));
  r.g.up(2);
  assert.deepEqual(r.buttons(), ['press left']);
  r.g.up(1);
  assert.deepEqual(r.buttons(), ['press left', 'release left']);
});

test('three fingers: tap is a middle click, swipe is the wheel', () => {
  const r = rig();
  for (const id of [1, 2, 3]) r.g.down(id, 100 * id, 100);
  r.wait(80);
  for (const id of [1, 2, 3]) r.g.up(id);
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['press middle', 'release middle']);

  const s = rig();
  for (const id of [1, 2, 3]) s.g.down(id, 100 * id, 100);
  for (const y of [130, 160, 190]) for (const id of [1, 2, 3]) s.g.move(id, 100 * id, y);
  for (const id of [1, 2, 3]) s.g.up(id);
  s.wait(1000);
  assert.deepEqual(new Set(s.kinds()), new Set(['wheel 0 1']));
});

test('two fingers zoom and pan the picture, and never click', () => {
  const r = rig();
  r.g.down(1, 100, 100);
  r.g.down(2, 200, 100);
  r.g.move(2, 260, 100);
  r.g.move(2, 320, 100);
  r.g.up(1);
  r.g.move(2, 400, 100);
  r.g.up(2);
  r.wait(1000);
  assert.ok(r.kinds().includes('view in'));
  assert.ok(r.kinds().every((k) => k.startsWith('view')));
});

/** Two fingers land and lift a little apart, as they do; `drift` is what they wander meanwhile. */
function twoFingerTap(r, { x = 100, y = 100, apart = 60, forMs = 120, drift = 0 } = {}) {
  r.g.down(1, x, y);
  r.wait(20);
  r.g.down(2, x + apart, y);
  r.wait(forMs);
  if (drift) (r.g.move(1, x + drift, y), r.g.move(2, x + apart + drift, y));
  r.g.up(2);
  r.wait(15);
  r.g.up(1);
}

test('a two-finger tap is one right click where the cursor is', () => {
  for (const canPan of [false, true]) {
    for (const drift of [0, 6]) {
      const r = rig({ canPan });
      twoFingerTap(r, { drift });
      r.wait(1000);
      assert.deepEqual(r.kinds(), ['press right', 'release right'], `${canPan} ${drift}`);
    }
  }
});

test('touch mode: a two-finger tap clicks right between the fingers', () => {
  const r = rig({ mode: 'touch' });
  twoFingerTap(r, { x: 40, y: 50, apart: 60 });
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['jump 70 50', 'press right', 'release right']);
});

test('select with a tap, then a two-finger tap at once: left, then right', () => {
  const r = rig();
  r.tap();
  r.wait(80);
  twoFingerTap(r);
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['press left', 'release left', 'press right', 'release right']);
});

test('two fingers that rest, or join one that was moving, do not click', () => {
  const rest = rig();
  twoFingerTap(rest, { forMs: 700 });
  rest.wait(1000);
  assert.deepEqual(rest.kinds(), []);

  const joined = rig();
  joined.g.down(1, 100, 100);
  joined.g.move(1, 140, 100);
  joined.g.down(2, 200, 100);
  joined.wait(60);
  joined.g.up(2);
  joined.g.up(1);
  joined.wait(1000);
  assert.deepEqual(joined.buttons(), []);

  const barHeld = rig({ held: true });
  twoFingerTap(barHeld);
  barHeld.wait(1000);
  assert.deepEqual(barHeld.buttons(), []);
});

test('touch mode: beside the picture nothing is clicked, and a finger there still counts as one of two', () => {
  const hits = (x) => x >= 80;
  for (const act of [(r) => r.tap(20, 50), (r) => (r.g.down(1, 20, 50), r.wait(700), r.g.up(1)),
    (r) => (r.g.down(1, 20, 50), r.g.move(1, 120, 50), r.g.up(1)), (r) => twoFingerTap(r, { x: 10, apart: 60 })]) {
    const r = rig({ mode: 'touch', hits });
    act(r);
    r.wait(1000);
    assert.deepEqual(r.kinds(), []);
  }
  const edge = rig({ mode: 'touch', hits });
  twoFingerTap(edge, { x: 60, y: 50, apart: 60 }); // the first finger is beside it
  edge.wait(1000);
  assert.deepEqual(edge.kinds(), ['jump 90 50', 'press right', 'release right']);
});

test('at fit a two-finger drag scrolls', () => {
  const r = rig({ canPan: false });
  r.g.down(1, 100, 100);
  r.g.down(2, 200, 100);
  for (const y of [120, 150, 180]) (r.g.move(1, 100, y), r.g.move(2, 200, y));
  r.g.up(1);
  r.g.up(2);
  r.wait(1000);
  assert.deepEqual(new Set(r.kinds()), new Set(['wheel 0 1']));
});

test('with a bar button held, a finger only moves the cursor', () => {
  for (const mode of ['pad', 'touch']) {
    const r = rig({ mode, held: true });
    r.g.down(1, 100, 100);
    r.wait(700);
    r.g.move(1, 120, 120);
    r.g.up(1);
    r.wait(1000);
    assert.deepEqual(new Set(r.kinds()), new Set(['move 1 1']), mode);
  }
});

test('touch mode: tap clicks there, drag drags from where it began', () => {
  const r = rig({ mode: 'touch' });
  r.tap(40, 50);
  r.wait(1000);
  assert.deepEqual(r.kinds(), ['jump 40 50', 'press left', 'release left']);

  const s = rig({ mode: 'touch' });
  s.g.down(1, 10, 10);
  s.g.move(1, 60, 10);
  s.g.up(1);
  assert.deepEqual(s.kinds(), ['jump 10 10', 'press left', 'jump 60 10', 'release left']);
});

test('touch mode: a quick tap elsewhere is a click there, not a double click', () => {
  const r = rig({ mode: 'touch' });
  r.tap(40, 50);
  r.wait(60);
  r.tap(400, 50);
  r.wait(1000);
  assert.deepEqual(r.kinds(), [
    'jump 40 50', 'press left', 'release left', 'jump 400 50', 'press left', 'release left',
  ]);
});

test('touch mode: a double tap keeps the first point', () => {
  const r = rig({ mode: 'touch' });
  r.tap(40, 50);
  r.wait(60);
  r.tap(48, 55);
  r.wait(1000);
  assert.equal(r.kinds().filter((k) => k.startsWith('jump')).length, 1);
  assert.equal(r.buttons().length, 4);
});

test('text: Telex rewrites give the same word', () => {
  let pc = '';
  let prev = '  ';
  for (const next of ['  d', '  dd', '  đ', '  đu', '  đuo', '  đươ', '  đươn', '  đương', '  đường', '  đườn']) {
    const { back, add } = textDiff(prev, next);
    pc = Array.from(pc).slice(0, Array.from(pc).length - back).join('') + add;
    prev = next;
  }
  assert.equal(pc, 'đườn');
  assert.deepEqual(textDiff('  ', ' '), { back: 1, add: '' });
  assert.deepEqual(textDiff('  a😀', '  a'), { back: 1, add: '' });
});

test('view: a point on a display with negative coordinates maps both ways', () => {
  const v = createView();
  v.setArea(1194, 790, 790);
  v.setFrame(1920, 1080, { x: -1920, y: 40, width: 1920, height: 1080 });
  const p = v.toRemote(597, 395);
  assert.ok(Math.abs(p.x + 960) < 1 && Math.abs(p.y - 580) < 1);
  const s = v.toScreen(p.x, p.y);
  assert.ok(Math.abs(s.x - 597) < 1 && Math.abs(s.y - 395) < 1);
  assert.deepEqual(v.clampPoint(500, -90), { x: -1, y: 40 });
});

test('view: pinch keeps the point under the fingers, and follow brings the cursor back', () => {
  const v = createView();
  v.setArea(1194, 790, 790);
  v.setFrame(1920, 1080, { x: 0, y: 0, width: 1920, height: 1080 });
  assert.equal(v.canPan(), false);
  const before = v.toRemote(500, 400);
  v.zoomBy(2, 500, 400, 0, 0);
  const after = v.toRemote(500, 400);
  assert.ok(Math.abs(before.x - after.x) < 1 && Math.abs(before.y - after.y) < 1);
  assert.equal(v.canPan(), true);
  v.follow(1919, 1079);
  const s = v.toScreen(1919, 1079);
  assert.ok(s.x <= 1194 && s.y <= 790 && s.x > 0 && s.y > 0);
  v.zoomBy(0.01, 500, 400, 0, 0);
  assert.equal(v.canPan(), false);
});

test('view: with the keyboard open the bottom of the screen can be reached', () => {
  const v = createView();
  v.setArea(1194, 790, 400);
  v.setFrame(1920, 1080, { x: 0, y: 0, width: 1920, height: 1080 });
  v.follow(900, 1079);
  assert.ok(v.toScreen(900, 1079).y <= 400);
});
