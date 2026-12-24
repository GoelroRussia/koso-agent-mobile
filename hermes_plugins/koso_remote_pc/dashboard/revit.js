// What the app adds to the PC page for Revit: what is selected, and hold to talk.
// It runs right after controls.js and draws in its frame. Without the app's channel (`KosoApp`, `__kosoKey`: an
// older app, a plain browser) it does nothing.
//
// The page asks, the app decides: it fetches only this plugin's read-only routes, hears the words itself and adds the
// text about Revit from the plugin, so nothing in this page can put words into a chat. Shown texts are Vietnamese.
(() => {
  'use strict';
  const pc = window.__kosoPc;
  const app = window.KosoApp;
  const key = window.__kosoKey;
  delete window.__kosoKey;
  if (!pc || !pc.doc || pc.fromApp || !app || !key) return;
  const { doc, bar } = pc;

  // ---- the app

  const tell = (message) => app.postMessage(JSON.stringify({ key, ...message }));
  const waiting = new Map();
  let asked = 0;
  const get = (path) => new Promise((done, fail) => {
    const id = ++asked;
    waiting.set(id, { done, fail });
    setTimeout(() => waiting.delete(id) && fail(new Error('no answer')), 20000);
    tell({ do: 'get', id, path });
  });
  pc.fromApp = (m) => {
    if (m.event === 'talk') return void onTalk(m);
    if (m.event === 'selection') {
      picked = m.body;
      return void paintAbove();
    }
    if (m.event === 'nochat') return void say('Chưa có chat nào', 'Giữ nút "Giữ để nói" để bắt đầu', 3500);
    if (m.event === 'colors') {
      for (const name of ['back', 'ink']) doc.body.style.setProperty(`--${name}`, m[name]);
      return;
    }
    if (m.event === 'hold') {
      if (m.on) pc.letGo();
      shield.style.display = m.on ? 'block' : 'none';
      return;
    }
    const one = waiting.get(m.id);
    if (!one || !waiting.delete(m.id)) return;
    m.status === 200 ? one.done(m.body) : one.fail(new Error(String(m.status)));
  };

  // While something of the app lies over the page, a touch on it can arrive here as well. This takes them all.
  const shield = document.createElement('div');
  shield.id = 'koso-shield';
  shield.style.cssText = 'position:fixed;inset:0;z-index:2147483647;display:none;touch-action:none';
  document.body.append(shield); // after the frame, so above it
  for (const name of ['touchstart', 'touchmove', 'touchend', 'pointerdown', 'mousedown', 'click', 'wheel', 'contextmenu']) {
    shield.addEventListener(name, (e) => { e.preventDefault(); e.stopPropagation(); }, { passive: false });
  }

  // ---- elements

  const el = (tag, id, html = '') => {
    const made = doc.createElement(tag);
    if (id) made.id = id;
    made.innerHTML = html;
    return made;
  };
  const text = (node, value) => {
    node.textContent = value ?? '';
    return node;
  };
  doc.head.append(el('style', '', `
  #bar #talk{background:#1c84ff;color:#fff;border-radius:20px;padding:0 18px}
  #bar #talk.on{background:#cf2d56}
  #above{position:absolute;z-index:6;display:none;inset:auto 12px calc(var(--floor) + 2px);width:fit-content;max-width:680px;margin:0 auto;
    padding:7px 8px 7px 16px;border:2px solid #1c84ff;border-radius:22px;box-sizing:border-box;background:#fff;box-shadow:0 2px 12px rgba(0,0,0,.3)}
  #above.on{display:flex;align-items:center;gap:10px}
  #above small{font-weight:400;color:#5b6b7a}
  #above b{font-weight:600;max-height:6.5em;overflow:hidden}
  #above.say{border-color:#cf2d56;padding-right:16px;display:block;text-align:center}
  #above.say small{display:block;margin-top:3px}
  #above button{font:inherit;width:36px;height:30px;border:0;background:none;color:#5b6b7a}
  body.away #above{display:none}`));

  const chatButton = text(el('button', 'chat'), 'Chat');
  const talkButton = text(el('button', 'talk'), 'Giữ để nói');
  bar.insertBefore(chatButton, doc.getElementById('sep'));
  bar.append(talkButton);
  const above = el('div', 'above', '<b></b><small></small><button aria-label="Bỏ phần đang chọn">✕</button>');
  doc.body.append(above);
  const show = (node, on) => (node.style.display = on ? '' : 'none');

  // This app gives up its own title row while the bar shows, and puts its Close and Reload over the bar's ends.
  if (window.__kosoApi >= 3) {
    bar.style.padding = '4px 56px';
    pc.on('show', () => tell({ do: 'bar', on: true }));
    pc.on('hide', () => tell({ do: 'bar', on: false }));
  }

  // ---- what is selected

  let picked = null;
  let dropped = false; // he tapped ✕: what he says is not about it
  let saying = false;
  function paintAbove() {
    const on = !saying && !dropped && picked?.state === 'ok';
    above.classList.toggle('say', saying);
    above.classList.toggle('on', on || saying);
    if (on) {
      text(above.children[0], picked.label);
      text(above.children[1], picked.detail);
    }
    show(above.children[2], on);
  }
  let timer = 0;
  let asking = false;
  let again = false;
  let quietUntil = 0;
  function look(wait) {
    clearTimeout(timer);
    timer = setTimeout(async () => {
      if (asking) return void (again = true);
      asking = true;
      try {
        picked = await get('selection');
      } catch (_) {
        picked = null;
      }
      asking = false;
      // Revit is in a dialog or a long command: questions would only queue up there.
      if (picked?.state === 'busy') quietUntil = Date.now() + 15000; // as long as one waits there
      paintAbove();
      if (again) {
        again = false;
        look(300);
      }
    }, wait);
  }
  pc.on('click', () => {
    dropped = false;
    if (Date.now() > quietUntil) look(700); // Revit first takes the click
  });
  above.children[2].addEventListener('click', () => {
    dropped = true;
    paintAbove();
  });

  // ---- hold to talk

  // Every press has a number and the app's answers name it: the words of one may still be on their way while he says
  // the next. (Apps before 5.5.7-PC5 send no number.)
  const HINT = 'Thả tay để gửi · kéo lên để huỷ';
  let held = null; // {n, node, from, away, on, ended, why}
  let presses = 0;
  const onWay = new Map(); // press -> its words, until they arrived
  let missed = null; // [words, why] of an earlier press, which failed while he spoke
  let lostUntil = 0;
  let hush = 0;
  function say(words, hint = '', forMs = 0) {
    clearTimeout(hush);
    saying = true;
    text(above.children[0], words);
    text(above.children[1], hint);
    paintAbove();
    if (forMs) hush = setTimeout(quiet, forMs);
  }
  function quiet() {
    clearTimeout(hush);
    saying = false;
    paintAbove();
  }
  let heard = '';
  const lead = () => heard || (held?.ended ? 'Chưa nghe được gì' : held?.on ? 'Đang nghe…' : 'Đang bật micro…');
  const hint = () => (held?.away ? 'Thả tay để huỷ' : !held?.ended ? HINT
    : `Micro đã ngừng nghe${held.why ? ` (${held.why})` : ''} · thả tay ${heard ? 'để gửi' : 'rồi giữ lại'}`);
  function lose(words, why) {
    missed = null;
    lostUntil = Date.now() + 6000;
    say(words ? `Chưa gửi được: "${words}"` : 'Chưa gửi được', why || 'Giữ nút rồi nói lại', 6000);
  }
  function onTalk({ n, state, text: words = '', why = '' }) {
    const mine = held && (n === undefined || n === held.n);
    if (state === 'listening' || state === 'ended') {
      if (!mine) return;
      heard = words || heard;
      Object.assign(held, { on: true, ended: state === 'ended', why });
      return void say(lead(), hint());
    }
    if (state === 'sending') onWay.set(n, words);
    const said = onWay.get(n);
    if (state === 'sent' || state === 'error') onWay.delete(n);
    if (held && !mine) {
      if (state === 'error') missed = [said, words];
      return;
    }
    if (mine && (n !== undefined || state === 'denied' || state === 'error')) {
      // The app ended this press; letting go must not write over the reason.
      held.node.classList.remove('on');
      tell({ do: 'talk', n: held.n, on: false, send: false });
      held = null;
    }
    if (state === 'error') lose(said, words);
    else if (missed) lose(...missed);
    else if (state === 'denied') say('Chưa có quyền micro', 'Vào Cài đặt > KOSO AGENT, bật Micro và Nhận dạng giọng nói', 7000);
    else if (state === 'empty') say('Không nghe rõ', 'Giữ nút rồi nói lại', 2500);
    else if (state === 'ready') say('Micro đã sẵn sàng', 'Giữ nút để nói', 2500);
    else if (state === 'untouched') say('Micro chưa bật', 'Giữ lại nút để nói', 2500);
    else if (Date.now() < lostUntil) return; // time to read what did not arrive
    else if (state === 'sending') say(words, 'Đang gửi…');
    else if (state === 'sent') say(words, 'Đã gửi cho agent', 1800);
    else if (!held) quiet();
  }
  function letGo(send) {
    if (!held) return;
    const { n, node, away } = held;
    held = null;
    node.classList.remove('on');
    const go = send && !away;
    tell({ do: 'talk', n, on: false, send: go });
    go ? say(heard || 'Đang nghe nốt…', 'Đang gửi…', 15000) : quiet();
  }
  function holdToTalk(node, about) {
    node.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      if (held) return;
      node.setPointerCapture(e.pointerId);
      node.classList.add('on');
      held = { n: ++presses, node, from: e.clientY, away: false };
      heard = '';
      lostUntil = 0;
      say(lead(), HINT);
      tell({ do: 'talk', n: held.n, on: true, ...about() });
    });
    node.addEventListener('pointermove', (e) => {
      if (held?.node !== node) return;
      const away = held.from - e.clientY > 60;
      if (away === held.away) return;
      held.away = away;
      say(lead(), hint());
    });
    node.addEventListener('pointerup', () => letGo(true));
    for (const name of ['pointercancel', 'lostpointercapture']) node.addEventListener(name, () => letGo(false));
  }
  // The app reads what is selected at this moment and shows it here too.
  holdToTalk(talkButton, () => ({ selection: !dropped }));
  chatButton.addEventListener('click', () => tell({ do: 'panel' }));
  pc.on('hide', () => letGo(false));
})();
0;
