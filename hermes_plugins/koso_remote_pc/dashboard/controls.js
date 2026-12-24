// AnyDesk-style controls over RustDesk's web client, for the KOSO Agent app's PC page.
//
// The app runs this file in https://rustdesk.com/web/ after the page has loaded. It wraps the
// page's public hooks (onVideoFrame, onRgba, onCursorData, onGlobalEvent), draws the picture and
// the cursor itself, and sends mouse and keys with RustDesk's own setByName(). It shows only after
// the first picture, so RustDesk's password page is never covered or read. When a hook is missing
// it does nothing and RustDesk's own controls stay.
(function () {
  'use strict';

  // ---------------------------------------------------------------- gestures

  const SLOP = 8; // px a resting finger may wander
  const HOLD_MS = 500; // right click
  const TAP_GAP_MS = 220; // the press of a tap waits this long for a second tap
  const DRAG_MS = 180; // second tap held this long is a drag
  const TAP_MS = 400; // a tap of two or three fingers is over by then
  const NEAR = 36; // px between two taps of a double tap (touch mode)

  /**
   * Fingers to mouse. A tap presses at once and releases a little later: a second finger-down in
   * between continues the same press as a drag, so a drag never starts with a double click.
   * Two fingers: a tap is a right click, a drag scrolls (or moves the zoomed picture), a pinch zooms.
   */
  function createGestures({ mode, held, canPan, hits = () => true, later, cancel, out, now = () => Date.now() }) {
    const fingers = new Map();
    let state = 'idle';
    let start = null; // where the first finger, or the centre of several, began
    let startedAt = 0;
    let spread = 0;
    let last = null; // centre and spread at the last move
    let timer = null;
    let pressed = false;
    let tapAt = null; // the last tap, while its press is still down
    let pair = false; // the second finger joined one that had not moved

    const stop = () => {
      if (timer !== null) cancel(timer);
      timer = null;
    };
    const after = (ms, fn) => {
      stop();
      timer = later(() => {
        timer = null;
        fn();
      }, ms);
    };
    const press = () => {
      pressed = true;
      out.press('left');
    };
    const release = () => {
      if (pressed) out.release('left');
      pressed = false;
      tapAt = null;
    };
    const click = (button) => {
      out.press(button);
      out.release(button);
    };
    const touch = () => mode() === 'touch';
    /**
     * Touch mode clicks where the fingers are. Beside the picture that would be the PC's screen edge (a Close
     * button, say), so nothing is clicked there. The touchpad clicks where the cursor is.
     */
    const aim = () => {
      if (!touch()) return true;
      if (!hits(start.x, start.y)) return false;
      out.jump(start.x, start.y);
      return true;
    };
    const measure = () => {
      const all = [...fingers.values()];
      const x = all.reduce((sum, f) => sum + f.x, 0) / all.length;
      const y = all.reduce((sum, f) => sum + f.y, 0) / all.length;
      const s = all.length > 1 ? Math.hypot(all[0].x - all[1].x, all[0].y - all[1].y) : 0;
      return { x, y, s };
    };
    const far = (a, b, d) => Math.hypot(a.x - b.x, a.y - b.y) > d;

    function down(id, x, y) {
      fingers.set(id, { x, y });
      if (state === 'drag' || state === 'dead') return; // a palm or an extra finger
      const n = fingers.size;
      const waiting = tapAt; // the tap whose press is still down
      stop();
      last = start = measure();
      if (n === 1) {
        startedAt = now();
        if (held()) {
          release();
          state = 'move';
        } else if (waiting && (!touch() || !far(waiting, start, NEAR))) {
          state = 'second';
          after(DRAG_MS, () => (state = 'drag'));
        } else {
          release();
          state = 'pending';
          after(HOLD_MS, () => {
            state = 'dead';
            if (aim()) click('right');
          });
        }
        return;
      }
      release();
      spread = start.s;
      pair = n === 2 && (state === 'pending' || state === 'second');
      state = n === 2 ? 'two' : n === 3 ? 'three' : 'dead';
    }

    function move(id, x, y) {
      const f = fingers.get(id);
      if (!f) return;
      f.x = x;
      f.y = y;
      if (state === 'idle' || state === 'dead') return;
      if (state === 'drag' && id !== fingers.keys().next().value) return;
      const at = state === 'drag' ? { x, y, s: 0 } : measure();
      const dx = at.x - last.x;
      const dy = at.y - last.y;
      const moved = far(at, start, SLOP);

      if (state === 'pending' && moved) {
        stop();
        if (!touch()) {
          state = 'move';
        } else if (aim()) {
          press();
          state = 'drag';
        } else {
          state = 'dead';
          return;
        }
      } else if (state === 'second' && moved) {
        stop();
        state = 'drag';
      } else if (state === 'two') {
        if (Math.abs(at.s - spread) > 24) state = 'view';
        else if (far(at, start, 12)) state = canPan() ? 'view' : 'wheel';
      } else if (state === 'three' && far(at, start, 12)) {
        state = 'wheel';
      }

      if (state === 'move') out.move(dx, dy);
      else if (state === 'drag') touch() ? out.jump(at.x, at.y) : out.move(dx, dy);
      else if (state === 'wheel') out.wheel(dx, dy);
      else if (state === 'view') out.view(last.s > 0 ? at.s / last.s : 1, at.x, at.y, dx, dy);
      last = at;
    }

    function up(id) {
      const first = fingers.keys().next().value;
      if (!fingers.delete(id)) return;
      if (state === 'drag' && id !== first) return;
      if (state === 'pending') {
        stop();
        if (aim()) {
          press();
          tapAt = start;
          after(TAP_GAP_MS, release);
        }
      } else if (state === 'second') {
        const at = tapAt;
        release();
        press();
        tapAt = at;
        after(60, release);
      } else if (state === 'drag') {
        release();
      } else if (state === 'two' && pair && now() - startedAt < TAP_MS) {
        if (aim()) click('right');
      } else if (state === 'three' && now() - startedAt < TAP_MS) {
        click('middle');
      }
      state = fingers.size ? 'dead' : 'idle';
    }

    /** iOS took the fingers away, or the layer hides. */
    function drop() {
      stop();
      release();
      fingers.clear();
      state = 'idle';
    }

    return { down, move, up, cancel: drop };
  }

  // -------------------------------------------------------------------- text

  /** What turns `prev` into `next` at its end: characters to delete, then text to type. */
  function textDiff(prev, next) {
    const a = Array.from(prev);
    const b = Array.from(next);
    let same = 0;
    while (same < a.length && same < b.length && a[same] === b[same]) same++;
    return { back: a.length - same, add: b.slice(same).join('') };
  }

  // -------------------------------------------------------------------- view

  /** Where the picture sits in the page. Remote points are the PC's own desktop coordinates. */
  function createView() {
    let W = 1; // the page
    let H = 1;
    let vis = 1; // height above the keyboard
    let fw = 0; // the picture
    let fh = 0;
    let d = { x: 0, y: 0, width: 1, height: 1 }; // its display on the PC
    let s = 1;
    let tx = 0;
    let ty = 0;

    const fit = () => (fw && fh ? Math.min(W / fw, H / fh) : 1);
    const inside = (t, size, room) => (size <= room ? (room - size) / 2 : Math.min(0, Math.max(room - size, t)));
    const settle = () => {
      s = Math.min(Math.max(s, fit()), Math.max(4, fit() * 4));
      tx = inside(tx, fw * s, W);
      ty = inside(ty, fh * s, vis);
    };
    const toScreen = (x, y) => ({
      x: tx + ((x - d.x) * fw * s) / d.width,
      y: ty + ((y - d.y) * fh * s) / d.height,
    });
    return {
      setArea(w, h, visible) {
        const wasFit = s <= fit() * 1.01;
        W = w;
        H = h;
        vis = Math.min(h, visible);
        if (wasFit) s = fit();
        settle();
      },
      setFrame(w, h, display) {
        const same = w === fw && h === fh && display.x === d.x && display.y === d.y;
        fw = w;
        fh = h;
        d = display;
        if (!same) {
          s = fit();
          settle();
        }
        return !same;
      },
      canPan: () => s > fit() * 1.01 || fh * s > vis + 1,
      zoomBy(k, x, y, dx, dy) {
        const was = s;
        s = Math.min(Math.max(s * k, fit()), Math.max(4, fit() * 4));
        tx = x - ((x - dx - tx) * s) / was;
        ty = y - ((y - dy - ty) * s) / was;
        settle();
      },
      follow(x, y) {
        const p = toScreen(x, y);
        const mx = W * 0.12;
        const my = vis * 0.12;
        if (p.x < mx) tx += mx - p.x;
        if (p.x > W - mx) tx -= p.x - (W - mx);
        if (p.y < my) ty += my - p.y;
        if (p.y > vis - my) ty -= p.y - (vis - my);
        settle();
      },
      toScreen,
      hits: (x, y) => x >= tx && y >= ty && x < tx + fw * s && y < ty + fh * s,
      toRemote: (x, y) => ({
        x: d.x + ((x - tx) * d.width) / (fw * s),
        y: d.y + ((y - ty) * d.height) / (fh * s),
      }),
      clampPoint: (x, y) => ({
        x: Math.min(Math.max(x, d.x), d.x + d.width - 1),
        y: Math.min(Math.max(y, d.y), d.y + d.height - 1),
      }),
      /** Remote pixels under one page pixel. */
      perPixel: () => d.width / (fw * s || 1),
      get: () => ({ s, tx, ty }),
    };
  }

  if (typeof module !== 'undefined' && module.exports) {
    module.exports = { createGestures, createView, textDiff };
    return;
  }

  // ------------------------------------------------------------------- layer

  if (window.__kosoPc || typeof window.setByName !== 'function') return;
  const pc = (window.__kosoPc = { version: 2 });
  const listeners = { click: [], layout: [], hide: [] }; // for revit.js
  const fire = (name) => {
    for (const fn of listeners[name]) {
      try {
        fn();
      } catch (error) {
        console.error('koso pc', name, error);
      }
    }
  };

  const STORE = 'koso.pc';
  const prefs = { mode: 'pad', small: false, x: null, y: null };
  try {
    Object.assign(prefs, JSON.parse(localStorage.getItem(STORE) || '{}'));
  } catch (_) {}
  const save = () => {
    try {
      localStorage.setItem(STORE, JSON.stringify(prefs));
    } catch (_) {}
  };

  // An own document: RustDesk listens for keys on the whole page, and typing would arrive twice.
  const frame = document.createElement('iframe');
  frame.id = 'koso-pc';
  frame.style.cssText = 'position:fixed;border:0;margin:0;padding:0;z-index:2147483647;display:none;background:transparent';
  document.body.appendChild(frame);
  const doc = frame.contentDocument;
  doc.body.innerHTML = `
<style>
  html,body{margin:0;height:100%;overflow:hidden;background:transparent;touch-action:none;
    -webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent;
    font:600 13px -apple-system,"Segoe UI",sans-serif;color:#1c2733}
  #stage{position:absolute;inset:0;overflow:hidden;background:#20262d;touch-action:none}
  #pic,#cur{position:absolute;left:0;top:0;transform-origin:0 0;pointer-events:none}
  #ring{position:absolute;width:56px;height:56px;margin:-28px;border-radius:50%;border:3px solid #1c84ff;
    opacity:0;pointer-events:none}
  #ring.on{animation:r .35s ease-out}
  @keyframes r{from{opacity:.9;transform:scale(.4)}to{opacity:0;transform:scale(1.3)}}
  #bar{position:absolute;display:flex;flex-wrap:wrap;gap:4px;padding:5px;border-radius:14px;max-width:calc(100vw - 16px);
    box-sizing:border-box;background:rgba(255,255,255,.93);box-shadow:0 2px 14px rgba(0,0,0,.35);touch-action:none}
  #bar button,#chip{font:inherit;color:inherit;height:40px;min-width:42px;padding:0 10px;border:0;border-radius:10px;
    background:#e9edf2;touch-action:none}
  #bar button.on{background:#1c84ff;color:#fff}
  #bar #grip{background:none;min-width:26px;padding:0 4px;color:#8494a5}
  #bar.small>:not(#grip):not(#fold):not(#talk){display:none}
  #bar i{width:1px;margin:6px 2px;background:#cfd7e0}
  #text{position:absolute;left:0;top:0;width:1px;height:1px;opacity:0;border:0;padding:0;font-size:16px;resize:none}
  #chip{position:absolute;inset:0;width:100%;height:100%;display:none;background:#1c84ff;color:#fff}
  body.away #stage,body.away #bar,body.away #text{display:none} body.away #chip{display:block}
</style>
<div id="stage"><canvas id="pic"></canvas><canvas id="cur"></canvas><div id="ring"></div></div>
<textarea id="text" autocapitalize="off" autocomplete="off" autocorrect="off" spellcheck="false" aria-label="Bàn phím"></textarea>
<div id="bar">
  <button id="grip" aria-label="Di chuyển thanh">⠿</button>
  <button id="mode"></button><i></i>
  <button data-hold="left">Trái</button><button data-hold="middle">Giữa</button><button data-hold="right">Phải</button><i></i>
  <button data-mod="VK_CONTROL">Ctrl</button><button data-mod="VK_SHIFT">Shift</button><button data-mod="VK_MENU">Alt</button>
  <button data-key="VK_ESCAPE">Esc</button><button id="keys">Bàn phím</button><i id="sep"></i>
  <button id="menu">RustDesk</button><button id="fold"></button>
</div>
<button id="chip">Điều khiển</button>`;
  const $ = (id) => doc.getElementById(id);
  const stage = $('stage');
  const pic = $('pic');
  const cur = $('cur');
  const bar = $('bar');
  const text = $('text');
  const paint = pic.getContext('2d', { alpha: false });

  const view = createView();
  let displays = []; // {x, y, width, height, embedded}
  let display = -1; // the one in the picture
  let pos = null; // the cursor, in the PC's coordinates
  let ready = false; // a picture has arrived in this session
  let shown = false;
  let byPrompt = ''; // the kind of RustDesk message it stepped aside for
  let lost = null; // buttons that were down when the connection was lost
  let passed = 0; // pictures also given to RustDesk, which waits for its first ones
  let myMove = 0; // when we last moved the cursor

  // ---- to the PC

  const call = (name, value) => window.setByName(name, value);
  const flags = () => ({
    ctrl: String(mods.has('VK_CONTROL')),
    shift: String(mods.has('VK_SHIFT')),
    alt: String(mods.has('VK_MENU')),
  });
  const mouse = (msg) => call('send_mouse', JSON.stringify({ ...msg, ...flags() }));
  const WIRE = { left: 'left', right: 'right', middle: 'wheel' };
  const buttons = new Map(); // button -> who holds it: 'finger', 'bar', 'mouse'
  const mods = new Set();
  let moveDue = false;

  function flushMove() {
    if (!moveDue || !pos) return;
    moveDue = false;
    mouse({ x: String(Math.round(pos.x)), y: String(Math.round(pos.y)) });
  }
  function press(button, who) {
    if (buttons.has(button)) return void buttons.get(button).add(who);
    clear(); // the next letter belongs to whatever this click picks
    moveDue = !!pos; // the PC clicks where its cursor is: make sure that is ours
    flushMove();
    buttons.set(button, new Set([who]));
    mouse({ type: 'down', buttons: WIRE[button] });
  }
  function release(button, who) {
    const holders = buttons.get(button);
    if (!holders || (who && (!holders.delete(who) || holders.size))) return;
    flushMove();
    buttons.delete(button);
    mouse({ type: 'up', buttons: WIRE[button] });
    if (button === 'left') fire('click');
  }
  // Every key names the held modifiers: the PC lets go of those a message does not mention.
  const key = (name, down, once) =>
    call('input_key', JSON.stringify({ name, down: String(down), press: String(once), ...flags() }));
  const tapKey = (name) => key(name, false, true);
  function setMod(name, on) {
    if (on === mods.has(name)) return;
    on ? mods.add(name) : mods.delete(name);
    key(name, on, false);
    bar.querySelector(`[data-mod=${name}]`).classList.toggle('on', on);
  }
  function releaseAll() {
    gestures.cancel();
    for (const b of [...buttons.keys()]) release(b);
    for (const m of [...mods]) setMod(m, false);
    bar.querySelectorAll('[data-hold]').forEach((b) => b.classList.remove('on'));
  }

  // ---- picture and cursor

  let drawDue = false;
  function redraw() {
    if (drawDue) return;
    drawDue = true;
    requestAnimationFrame(() => {
      drawDue = false;
      flushMove();
      const { s, tx, ty } = view.get();
      pic.style.transform = `translate3d(${tx}px,${ty}px,0) scale(${s})`;
      const hide = !pos || displays[display]?.embedded;
      cur.style.display = hide ? 'none' : 'block';
      if (hide) return;
      const p = view.toScreen(pos.x, pos.y);
      const k = Math.min(Math.max(s, 0.75), 1.5);
      cur.style.transform = `translate3d(${p.x - shape.hotx * k}px,${p.y - shape.hoty * k}px,0) scale(${k})`;
    });
  }

  const shapes = new Map();
  let shape = { hotx: 0, hoty: 0 };
  function useShape(id) {
    const next = shapes.get(String(id));
    if (!next) return;
    shape = next;
    cur.width = next.data.width;
    cur.height = next.data.height;
    cur.getContext('2d').putImageData(next.data, 0, 0);
    redraw();
  }
  function plainArrow() {
    cur.width = 16;
    cur.height = 24;
    const c = cur.getContext('2d');
    c.fillStyle = '#fff';
    c.strokeStyle = '#000';
    c.beginPath();
    [[1, 1], [1, 17], [5, 13], [8, 20], [11, 19], [8, 12], [13, 12]].forEach(([x, y]) => c.lineTo(x, y));
    c.closePath();
    c.fill();
    c.stroke();
  }
  plainArrow();

  function onPicture(index, w, h, draw) {
    if (pic.width !== w || pic.height !== h) {
      pic.width = w;
      pic.height = h;
    }
    draw();
    const box = displays[index] || { x: 0, y: 0, width: w, height: h };
    const switched = index !== display;
    const known = display !== -1;
    display = index;
    if (view.setFrame(w, h, box)) {
      if (!pos || (switched && known)) {
        pos = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
        moveDue = known;
      }
      pos = view.clampPoint(pos.x, pos.y);
      redraw();
    }
    if (switched) markDisplays();
    if (!ready) {
      ready = true;
      if (lost) for (const b of lost) mouse({ type: 'up', buttons: WIRE[b] });
      lost = null;
      show();
    }
  }

  // ---- fingers

  const gestures = createGestures({
    mode: () => prefs.mode,
    held: () => bar.querySelector('[data-hold].on') !== null,
    canPan: view.canPan,
    hits: view.hits,
    later: (fn, ms) => setTimeout(fn, ms),
    cancel: clearTimeout,
    out: {
      move(dx, dy) {
        const t = performance.now();
        const speed = Math.hypot(dx, dy) / Math.min(Math.max(t - myMove, 4), 40);
        const gain = Math.min(Math.max(0.6 + speed * 1.1, 0.6), 2.6) * view.perPixel();
        place(pos.x + dx * gain, pos.y + dy * gain);
        view.follow(pos.x, pos.y);
      },
      jump(x, y) {
        const p = view.toRemote(x, y);
        place(p.x, p.y);
      },
      press(button) {
        press(button, 'finger');
        if (button !== 'left') ring();
      },
      release: (button) => release(button, 'finger'),
      wheel(dx, dy) {
        wheelBy(dy / 22);
      },
      view(k, x, y, dx, dy) {
        view.zoomBy(k, x, y, dx, dy);
        redraw();
      },
    },
  });
  function place(x, y) {
    pos = view.clampPoint(x, y);
    myMove = performance.now();
    moveDue = true;
    redraw();
  }
  let notch = 0;
  function wheelBy(n) {
    if (Math.sign(n) !== Math.sign(notch)) notch = 0;
    notch += n;
    const whole = Math.trunc(notch);
    if (!whole) return;
    notch -= whole;
    flushMove();
    mouse({ type: 'wheel', y: String(whole) });
  }
  function ring() {
    const p = view.toScreen(pos.x, pos.y);
    const r = $('ring');
    r.style.left = `${p.x}px`;
    r.style.top = `${p.y}px`;
    r.classList.remove('on');
    void r.offsetWidth;
    r.classList.add('on');
  }

  const eachTouch = (fn) => (e) => {
    e.preventDefault(); // also keeps the keyboard open and the page from zooming
    if (pos) for (const t of e.changedTouches) fn(t);
  };
  const hard = { passive: false };
  stage.addEventListener('touchstart', eachTouch((t) => gestures.down(t.identifier, t.clientX, t.clientY)), hard);
  stage.addEventListener('touchmove', eachTouch((t) => gestures.move(t.identifier, t.clientX, t.clientY)), hard);
  stage.addEventListener('touchend', eachTouch((t) => gestures.up(t.identifier)), hard);
  stage.addEventListener('touchcancel', () => gestures.cancel());
  for (const name of ['gesturestart', 'gesturechange', 'contextmenu', 'selectstart']) {
    doc.addEventListener(name, (e) => e.target !== text && e.preventDefault(), hard);
  }

  // A real mouse or trackpad on the iPad.
  // Browsers report a second button as a move, so what is down comes from `buttons`.
  const REAL = [['left', 1], ['right', 2], ['middle', 4]];
  const real = (fn) => (e) => {
    if (e.pointerType !== 'mouse' || !pos) return;
    const p = view.toRemote(e.clientX, e.clientY);
    place(p.x, p.y);
    fn(e);
    for (const [name, bit] of REAL) e.buttons & bit ? press(name, 'mouse') : release(name, 'mouse');
  };
  stage.addEventListener('pointermove', real(() => {}));
  stage.addEventListener('pointerdown', real((e) => {
    e.preventDefault();
    stage.setPointerCapture(e.pointerId);
  }));
  stage.addEventListener('pointerup', real(() => {}));
  stage.addEventListener('pointercancel', (e) => {
    if (e.pointerType === 'mouse') for (const [name] of REAL) release(name, 'mouse');
  });
  stage.addEventListener('wheel', (e) => {
    e.preventDefault();
    if (pos) wheelBy(-e.deltaY / (e.deltaMode ? 3 : 100));
  }, hard);

  // ---- bar

  const onTap = (el, fn) => el.addEventListener('click', fn);
  bar.addEventListener('mousedown', (e) => e.preventDefault()); // a button must not take the keyboard away
  bar.querySelectorAll('[data-hold]').forEach((el) => {
    const end = () => {
      if (!el.classList.contains('on')) return;
      el.classList.remove('on');
      release(el.dataset.hold, 'bar');
    };
    el.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      if (!pos) return;
      el.setPointerCapture(e.pointerId);
      el.classList.add('on');
      press(el.dataset.hold, 'bar');
    });
    el.addEventListener('pointerup', end);
    el.addEventListener('pointercancel', end);
    el.addEventListener('lostpointercapture', end);
  });
  bar.querySelectorAll('[data-mod]').forEach((el) => onTap(el, () => setMod(el.dataset.mod, !mods.has(el.dataset.mod))));
  bar.querySelectorAll('[data-key]').forEach((el) => onTap(el, () => {
    tapKey(el.dataset.key);
    clear();
    fire('click'); // Esc also changes what is selected
  }));
  onTap($('mode'), () => {
    gestures.cancel();
    prefs.mode = prefs.mode === 'pad' ? 'touch' : 'pad';
    save();
    label();
  });
  onTap($('fold'), () => {
    prefs.small = !prefs.small;
    save();
    label();
    layout();
  });
  onTap($('menu'), () => hide(''));
  onTap($('chip'), () => show());
  onTap($('keys'), () => (doc.activeElement === text ? text.blur() : text.focus()));
  function label() {
    $('mode').textContent = prefs.mode === 'pad' ? 'Touchpad' : 'Chạm';
    $('fold').textContent = prefs.small ? '＋' : '–';
    bar.classList.toggle('small', prefs.small);
  }
  function markDisplays() {
    bar.querySelectorAll('[data-display]').forEach((b) => b.remove());
    if (displays.length < 2) return;
    displays.forEach((_, i) => {
      const b = doc.createElement('button');
      b.dataset.display = i;
      b.textContent = String(i + 1);
      b.setAttribute('aria-label', `Màn hình ${i + 1}`);
      b.classList.toggle('on', i === display);
      onTap(b, () => {
        releaseAll();
        // Through RustDesk's page, so that it also knows; directly if that does nothing.
        const tell = toPage();
        if (tell) tell(JSON.stringify({ name: 'follow_current_display', display_idx: String(i) }));
        setTimeout(() => {
          if (display !== i) call('switch_display', JSON.stringify({ isDesktop: false, value: [i] }));
        }, 800);
      });
      bar.insertBefore(b, $('menu'));
    });
    layout();
  }

  let grab = null;
  $('grip').addEventListener('pointerdown', (e) => {
    e.preventDefault();
    e.target.setPointerCapture(e.pointerId);
    grab = { dx: e.clientX - bar.offsetLeft, dy: e.clientY - bar.offsetTop };
  });
  $('grip').addEventListener('pointermove', (e) => {
    if (!grab) return;
    prefs.x = e.clientX - grab.dx;
    prefs.y = e.clientY - grab.dy;
    layout();
  });
  for (const name of ['pointerup', 'pointercancel']) {
    $('grip').addEventListener(name, () => {
      grab = null;
      save();
    });
  }

  // ---- keyboard

  const BLANK = '  '; // something for Backspace to delete
  let typed = BLANK;
  const clear = () => {
    if (doc.activeElement !== text) return; // moving the caret would open the keyboard
    text.value = typed = BLANK;
    text.setSelectionRange(BLANK.length, BLANK.length);
  };
  text.addEventListener('input', (e) => {
    const { back, add } = textDiff(typed, text.value);
    typed = text.value;
    for (let i = 0; i < back; i++) tapKey('VK_BACK');
    add.split('\n').forEach((line, i) => {
      if (i) tapKey('VK_RETURN');
      if (!line) return;
      if (mods.has('VK_CONTROL') || mods.has('VK_MENU')) for (const c of line) tapKey(c.toLowerCase());
      else {
        call('input_string', line.normalize('NFC'));
        for (const m of mods) key(m, true, false); // text makes the PC let go of Shift
      }
    });
    if (!e.isComposing && (typed.length < BLANK.length || typed.length > 400 || typed.includes('\n'))) clear();
  });
  const KEYS = {
    Enter: 'VK_RETURN', Tab: 'VK_TAB', Escape: 'VK_ESCAPE', Delete: 'VK_DELETE', Home: 'VK_HOME', End: 'VK_END',
    PageUp: 'VK_PRIOR', PageDown: 'VK_NEXT', ArrowLeft: 'VK_LEFT', ArrowRight: 'VK_RIGHT', ArrowUp: 'VK_UP',
    ArrowDown: 'VK_DOWN',
  };
  text.addEventListener('keydown', (e) => {
    if (e.isComposing) return;
    const name = KEYS[e.key] || (/^F\d{1,2}$/.test(e.key) ? `VK_${e.key}` : '');
    const chord = (e.ctrlKey || e.metaKey || e.altKey) && e.key.length === 1;
    if (!name && !chord) return;
    e.preventDefault();
    const f = flags();
    call('input_key', JSON.stringify({
      name: name || e.key.toLowerCase(), down: 'false', press: 'true',
      ctrl: String(f.ctrl === 'true' || e.ctrlKey || e.metaKey), // Cmd on an iPad keyboard is Ctrl on the PC
      shift: String(f.shift === 'true' || e.shiftKey), alt: String(f.alt === 'true' || e.altKey),
    }));
    clear();
  });
  text.addEventListener('focus', () => {
    clear();
    $('keys').classList.add('on');
  });
  text.addEventListener('blur', () => $('keys').classList.remove('on'));

  // ---- layout, show and hide

  function layout() {
    const vv = window.visualViewport;
    const w = window.innerWidth;
    const h = window.innerHeight;
    const vis = Math.round(vv && vv.scale <= 1.01 ? vv.height : h);
    const css = frame.style;
    if (shown) {
      css.left = '0px';
      css.top = `${vv ? vv.offsetTop : 0}px`;
      css.width = `${w}px`;
      css.height = `${h}px`;
      view.setArea(w, h, vis);
      if (vis < h && pos) view.follow(pos.x, pos.y);
      bar.style.left = '0px'; // measure it unsqueezed by the right edge
      const x = prefs.x === null ? (w - bar.offsetWidth) / 2 : prefs.x;
      const y = prefs.y === null ? vis : prefs.y;
      bar.style.left = `${Math.max(8, Math.min(x, w - bar.offsetWidth - 8))}px`;
      bar.style.top = `${Math.max(8, Math.min(y, vis - bar.offsetHeight - 8))}px`;
      redraw();
      fire('layout');
    } else {
      css.left = `${w - 112}px`;
      css.top = `${Math.round(h / 2)}px`;
      css.width = '104px';
      css.height = '44px';
    }
  }
  function show() {
    shown = true;
    byPrompt = '';
    frame.style.display = 'block';
    doc.body.classList.remove('away');
    layout();
  }
  /** Back to RustDesk's own page, with a button to return. */
  function hide(prompt) {
    if (!shown) return;
    releaseAll();
    fire('hide');
    text.blur();
    shown = false;
    byPrompt = prompt;
    doc.body.classList.add('away');
    layout();
    call('refresh'); // RustDesk's page has an old picture
  }
  window.addEventListener('resize', layout);
  window.visualViewport?.addEventListener('resize', layout);
  window.visualViewport?.addEventListener('scroll', layout);
  window.addEventListener('pagehide', releaseAll);
  document.addEventListener('visibilitychange', () => document.hidden && releaseAll());

  // ---- from RustDesk

  /** Puts `fn(original, args)` before a page hook, which RustDesk sets and clears as it likes. */
  function hook(name, fn, alone = () => false) {
    let original = window[name];
    const mine = (...args) => fn(original, args);
    Object.defineProperty(window, name, {
      configurable: true,
      enumerable: true,
      get: () => (typeof original === 'function' || alone() ? mine : original),
      set: (value) => {
        original = value;
      },
    });
    return () => original;
  }
  const failed = (error) => {
    console.error('koso pc controls', error);
    hide('');
  };
  const wanted = () => !shown || passed < 3;

  hook('onVideoFrame', (original, [index, picture]) => {
    try {
      onPicture(index, picture.displayWidth, picture.displayHeight, () => paint.drawImage(picture, 0, 0));
    } catch (error) {
      failed(error);
    }
    if (original && wanted()) {
      passed++;
      return original(index, picture);
    }
    picture.close();
  }, () => shown);

  hook('onRgba', (original, [index, data]) => {
    try {
      const box = displays[index];
      if (box && data && data.length === box.width * box.height * 4) {
        const pixels = new Uint8ClampedArray(data.buffer, data.byteOffset, data.length);
        onPicture(index, box.width, box.height, () => paint.putImageData(new ImageData(pixels, box.width, box.height), 0, 0));
      }
    } catch (error) {
      failed(error);
    }
    if (original && wanted()) {
      passed++;
      return original(index, data);
    }
  });

  hook('onCursorData', (original, args) => {
    const [id, hotx, hoty, width, height, data] = args;
    try {
      if (width > 0 && height > 0 && data) {
        const pixels = new Uint8ClampedArray(data).slice(0, width * height * 4);
        shapes.set(String(id), { hotx, hoty, data: new ImageData(pixels, width, height) });
        useShape(id);
      }
    } catch (error) {
      console.error('koso pc cursor', error);
    }
    return original(...args);
  });

  // RustDesk reads the clipboard after every click. iPadOS answers with a "Paste" bubble, which
  // also swallows the next tap. Text still goes to the PC with the keyboard's own Paste.
  const clip = navigator.clipboard;
  for (const name of clip ? ['read', 'readText'] : []) {
    const original = clip[name];
    if (typeof original !== 'function') continue;
    Object.defineProperty(clip, name, {
      configurable: true,
      value: () => (shown ? Promise.reject(new Error('off while the PC controls show')) : original.call(clip)),
    });
  }

  const box = (d) => ({
    x: Number(d.x) || 0, y: Number(d.y) || 0, width: Number(d.width) || 1, height: Number(d.height) || 1,
    embedded: Number(d.cursor_embedded) === 1 || d.cursor_embedded === true || d.cursor_embedded === 'true',
  });
  const setDisplays = (list) => {
    displays = (typeof list === 'string' ? JSON.parse(list) : list || []).map(box);
    markDisplays();
  };
  function onEvent(e) {
    switch (e.name) {
      case 'peer_info':
        ready = false;
        passed = 0;
        display = -1;
        setDisplays(e.displays);
        break;
      case 'sync_peer_info':
        setDisplays(e.displays);
        break;
      case 'switch_display':
        if (displays[e.display]) displays[e.display] = box(e);
        break;
      case 'cursor_id':
        useShape(e.id);
        break;
      case 'cursor_position':
        // Someone moved the PC's own mouse, or the PC moved it.
        if (!buttons.size && performance.now() - myMove > 300) {
          pos = { x: Number(e.x), y: Number(e.y) };
          redraw();
        }
        break;
      case 'msgbox':
        if (!e.type || e.type === 'success') break;
        if (e.type === 'error') lost = new Set(['left', ...buttons.keys()]); // the PC may never hear these go up
        if (shown) hide(e.type);
        else if (byPrompt) byPrompt = e.type;
        break;
      case 'cancel_msgbox':
        if (byPrompt && e.tag === byPrompt) show();
        break;
    }
  }
  const toPage = hook('onGlobalEvent', (original, args) => {
    try {
      onEvent(JSON.parse(args[0]));
    } catch (error) {
      console.error('koso pc event', error);
    }
    return original(...args);
  });

  // The page may already be connected.
  const info = window.curConn && window.curConn._peerInfo;
  if (info && info.displays) setDisplays(info.displays);
  Object.assign(pc, { doc, bar, layout, on: (name, fn) => listeners[name].push(fn) });
  label();
  layout();
})();
0;
