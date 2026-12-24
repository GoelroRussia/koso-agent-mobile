// What the app adds to the PC page for Revit: what is selected, hold to talk, and the replay of what agents did.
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
    if (m.event === 'elsewhere') return void say(`Chat này thuộc hồ sơ "${m.profile || 'gốc'}"`, 'Đổi hồ sơ trong app rồi mở lại', 4500);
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
  #bar #talk,#replay #fix{background:#1c84ff;color:#fff;border-radius:20px;padding:0 18px}
  #bar #talk.on,#replay #fix.on{background:#cf2d56}
  #above{position:absolute;z-index:6;display:none;inset:auto 12px calc(var(--floor) + 2px);width:fit-content;max-width:680px;margin:0 auto;
    padding:7px 8px 7px 16px;border:2px solid #1c84ff;border-radius:22px;box-sizing:border-box;background:#fff;box-shadow:0 2px 12px rgba(0,0,0,.3)}
  #above.on{display:flex;align-items:center;gap:10px}
  #above small{font-weight:400;color:#5b6b7a}
  #above b{font-weight:600;max-height:6.5em;overflow:hidden}
  #above.say{border-color:#cf2d56;padding-right:16px;display:block;text-align:center}
  #above.say small{display:block;margin-top:3px}
  #above button{font:inherit;width:36px;height:30px;border:0;background:none;color:#5b6b7a}
  #replay{position:absolute;inset:var(--roof) 0 0;z-index:5;display:none;flex-direction:column;background:#dfe4ea}
  #replay.on{display:flex} #replay.on~#above{top:calc(var(--roof) + 58px);bottom:auto}
  body:has(#replay.on) :is(#mode,#keys,[data-display]){opacity:.35;pointer-events:none}
  #replay button{font:inherit;color:inherit;height:40px;padding:0 14px;border:0;border-radius:10px;background:#e9edf2;touch-action:none}
  #replay header{display:flex;align-items:center;gap:10px;padding:6px 10px;background:#fff}
  #replay header b{flex:1;text-align:center;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
  #shots{flex:1;position:relative;overflow:hidden;touch-action:none;min-height:0}
  #shots img{position:absolute;inset:0;width:100%;height:100%;object-fit:contain;pointer-events:none}
  #shots .tag{position:absolute;top:10px;padding:5px 12px;border-radius:14px;background:rgba(28,39,51,.85);color:#fff}
  #cut{position:absolute;top:0;bottom:0;width:4px;margin-left:-2px;background:#1c84ff;pointer-events:none}
  #cut i{position:absolute;left:-20px;top:45%;width:44px;height:44px;border-radius:50%;background:#1c84ff;color:#fff;font-style:normal;
    text-align:center;line-height:42px}
  #shots.made #tagNew{box-sizing:border-box;max-width:calc(100% - min(330px,60vw) - 36px);overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
  #tabs{display:flex;align-items:center;gap:8px;padding:8px 10px 0;overflow-x:auto;background:#fff;touch-action:pan-x;flex:none;font-weight:400}
  #tabs:empty{display:none}
  #replay #tabs button{flex:none;max-width:300px;overflow:hidden;white-space:nowrap;text-overflow:ellipsis;touch-action:pan-x;border:2px solid transparent}
  #replay #tabs button.on{border-color:#1c84ff;background:#e8f2ff} #tabs span{flex:none;color:#5b6b7a}
  #none{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;padding:30px;text-align:center;font-weight:400}
  #about{position:absolute;right:12px;top:12px;width:min(330px,60vw);max-height:calc(100% - 24px);overflow:auto;padding:12px 14px;
    box-sizing:border-box;border-radius:16px;background:rgba(255,255,255,.96);box-shadow:0 3px 16px rgba(0,0,0,.3);font-weight:400;touch-action:pan-y}
  #about b{display:block;font-size:15px} #about small{display:block;color:#5b6b7a;margin:4px 0} #about.bad b{color:#cf2d56}
  #about p{margin:6px 0;white-space:pre-line;overflow-wrap:anywhere;max-height:7.5em;overflow:hidden} #about div{display:flex;gap:8px;margin-top:8px;flex-wrap:wrap}
  #line{display:flex;gap:8px;padding:10px;overflow-x:auto;background:#fff;touch-action:pan-x;-webkit-overflow-scrolling:touch;flex:none}
  #replay #line button{flex:0 0 168px;height:124px;padding:5px;text-align:left;font-weight:400;font-size:12px;background:#f4f7fa;
    border:2px solid #d8dfe6;overflow:hidden;touch-action:pan-x;display:flex;flex-direction:column;gap:4px}
  #replay #line button.on{border-color:#1c84ff;box-shadow:0 0 0 3px rgba(28,132,255,.25)} #replay #line button.bad{border-color:#cf2d56}
  #line span{display:block;height:68px;flex:none;border-radius:6px;background:#e3e9ef center/cover no-repeat}
  #line em{font-style:normal;line-height:1.25;max-height:2.5em;overflow:hidden}
  body.away #above,body.away #replay{display:none}`));

  const replayButton = text(el('button', 'again'), 'Tua lại');
  const chatButton = text(el('button', 'chat'), 'Chat');
  const talkButton = text(el('button', 'talk'), 'Giữ để nói');
  bar.insertBefore(replayButton, doc.getElementById('sep'));
  bar.insertBefore(chatButton, doc.getElementById('sep'));
  bar.append(talkButton);
  const above = el('div', 'above', '<b></b><small></small><button aria-label="Bỏ phần đang chọn">✕</button>');
  const replay = el('div', 'replay', `
    <header><button id="shut">✕</button><b id="head"></b><button id="filter"></button></header>
    <div id="shots"><div id="none"></div><img id="old" alt=""><img id="new" alt=""><div id="cut"><i>⇔</i></div>
      <span class="tag" id="tagOld" style="left:12px">Trước</span><span class="tag" id="tagNew" style="left:0">Sau</span>
      <div id="about"><b></b><small></small><p></p><div><button id="open">Mở chat</button><button id="fix">Giữ để bảo sửa</button></div></div></div>
    <div id="tabs"></div><div id="line"></div>`);
  doc.body.append(replay, above);
  const $ = (id) => doc.getElementById(id);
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
    const on = !saying && !dropped && picked?.state === 'ok' && !replay.classList.contains('on');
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
  holdToTalk($('fix'), () => ({ selection: false, step: current?.id }));
  chatButton.addEventListener('click', () => tell({ do: 'panel' }));
  pc.on('hide', () => {
    letGo(false);
    close();
  });

  // ---- replay

  let list = []; // oldest first
  let current = null;
  let all = false;
  const pictures = new Map();
  /** A picture as a data URL, or null: Revit's window `before` or `after`, or `out1`.. which the command exported. The last few stay. */
  function picture(step, which, small = false) {
    if (!which.startsWith('out') && !step[which]) return Promise.resolve(null);
    const name = `${step.id}/${which}${small ? '?small=1' : ''}`;
    if (!pictures.has(name)) {
      pictures.set(name, get(`steps/${name}`).then((r) => `data:image/jpeg;base64,${r.jpeg}`, () => {
        pictures.delete(name);
        return null;
      }));
      const big = [...pictures.keys()].filter((k) => !k.includes('?'));
      if (big.length > 24) pictures.delete(big[0]);
    }
    return pictures.get(name);
  }
  const clock = (at, seconds) => new Date(at * 1000).toLocaleTimeString('vi-VN',
    { hour: '2-digit', minute: '2-digit', ...(seconds ? { second: '2-digit' } : {}) });
  const STATE = { ok: 'Xong', error: 'Lỗi', running: 'Đang chạy', unknown: 'Không rõ kết quả' };

  let cut = 50;
  function setCut(percent) {
    cut = Math.max(0, Math.min(100, percent));
    $('new').style.clipPath = both() ? `inset(0 0 0 ${cut}%)` : 'none';
    $('old').style.clipPath = both() ? `inset(0 ${100 - cut}% 0 0)` : 'none';
    $('cut').style.left = `${cut}%`;
    $('tagNew').style.left = both() ? `calc(${cut}% + 12px)` : '12px';
  }
  const both = () => Boolean($('old').src && $('new').src);
  function pick(step) {
    current = step;
    const bad = step.state === 'error';
    const [title, meta, note] = $('about').children;
    $('about').classList.toggle('bad', bad);
    text(title, step.label);
    text(meta, [clock(step.at, true), step.ms != null && `${(step.ms / 1000).toLocaleString('vi-VN', { maximumFractionDigits: 1 })} giây`,
      step.year && `Revit ${step.year}`, step.file].filter(Boolean).join(' · '));
    text(note, `${STATE[step.state] ?? step.state}${step.note ? `: ${step.note}` : ''}`);
    show($('open'), Boolean(step.session));
    for (const b of $('line').children) b.classList.toggle('on', b.dataset.id === String(step.id));
    $('line').querySelector('.on')?.scrollIntoView({ inline: 'center', block: 'nearest', behavior: 'smooth' });
    // What it exported is what it was about; Revit's window often shows something else then.
    const tabs = step.exported.map((title, i) => [i + 1, title]);
    if (step.before || step.after) tabs.push([0, 'Cửa sổ Revit']);
    $('tabs').replaceChildren(...(tabs.length > 1 ? tabs : []).map(([n, title]) => {
      const b = text(el('button'), title);
      b.dataset.n = n;
      b.addEventListener('click', () => view(n));
      return b;
    }));
    const rest = step.made - step.exported.length;
    if (rest > 0) $('tabs').append(text(el('span'), `và ${rest} ảnh nữa trên PC`));
    view(step.exported.length ? 1 : 0);
  }
  let viewed = 0;
  /** The nth picture the command exported, or 0: Revit's window before and after it. */
  async function view(n) {
    const step = current;
    viewed = n;
    for (const b of $('tabs').children) b.classList.toggle('on', b.dataset.n === String(n));
    const any = n || step.before || step.after;
    text($('none'), any ? 'Đang tải ảnh…' : step.write ? 'Bước này không có ảnh: Revit đang thu nhỏ, hoặc lệnh chạy trước khi bật ghi ảnh.'
      : 'Lệnh này chỉ đọc nên không chụp cửa sổ Revit.');
    const [before, after] = await Promise.all(n ? [null, picture(step, `out${n}`)] : [picture(step, 'before'), picture(step, 'after')]);
    if (current !== step || viewed !== n) return;
    for (const [id, src] of [['old', before], ['new', after]]) {
      src ? ($(id).src = src) : $(id).removeAttribute('src');
      show($(id), src);
    }
    if (!before && !after && any) text($('none'), 'Không tải được ảnh.');
    show($('none'), !before && !after);
    show($('cut'), both());
    show($('tagOld'), before);
    show($('tagNew'), after);
    text($('tagNew'), n ? step.exported[n - 1] : before && before === after ? 'Sau · giống hệt ảnh trước' : 'Sau');
    setCut(50);
    clear();
  }
  /** An exported picture is there to be checked, so the card must not lie on it. */
  function clear() {
    const { offsetWidth: w, offsetHeight: h } = $('about');
    const [box, made] = [$('shots'), viewed > 0];
    const beside = box.clientWidth > box.clientHeight;
    box.classList.toggle('made', made);
    Object.assign($('new').style, { width: made && beside ? `calc(100% - ${w + 24}px)` : '', top: made && !beside ? `${h + 24}px` : '',
      height: made && !beside ? `calc(100% - ${h + 24}px)` : '' });
  }
  doc.defaultView.addEventListener('resize', clear);
  async function load() {
    text($('filter'), all ? 'Tất cả lệnh' : 'Sửa + xuất ảnh');
    text($('head'), 'Đang tải…');
    try {
      list = (await get(`steps?limit=80${all ? '&all=1' : ''}`)).steps.reverse();
    } catch (_) {
      list = [];
      text($('head'), 'Không đọc được nhật ký lệnh Revit');
      return void empty();
    }
    text($('head'), list.length ? `Tua lại · ${clock(list[0].at)} – ${clock(list.at(-1).at)} · ${list.length} lệnh` : 'Tua lại');
    const line = $('line');
    line.replaceChildren(...list.map((step) => {
      const b = el('button', '', '<span></span><em></em>');
      b.dataset.id = step.id;
      b.classList.toggle('bad', step.state === 'error');
      text(b.children[1], `${step.state === 'error' ? '✕' : step.state === 'ok' ? '✓' : '…'} ${clock(step.at)} ${step.label}`);
      b.addEventListener('click', () => pick(step));
      return b;
    }));
    if (!list.length) return void empty('Chưa có lệnh nào.');
    line.scrollLeft = line.scrollWidth;
    pick(list.at(-1));
    thumbs(line);
  }
  function empty(words = '') {
    current = null;
    for (const id of ['line', 'tabs']) $(id).replaceChildren();
    for (const id of ['old', 'new', 'cut', 'tagOld', 'tagNew', 'about']) show($(id), false);
    for (const id of ['old', 'new']) $(id).removeAttribute('src');
    show($('none'), true);
    text($('none'), words);
  }
  /** Small pictures, only for what is in sight. */
  function thumbs(line) {
    seen?.disconnect();
    seen = new (doc.defaultView.IntersectionObserver)((entries) => {
      for (const { isIntersecting, target } of entries) {
        if (!isIntersecting) continue;
        seen.unobserve(target);
        const step = list.find((s) => String(s.id) === target.dataset.id);
        if (step) picture(step, step.exported.length ? 'out1' : step.after ? 'after' : 'before', true).then((src) => src && (target.children[0].style.backgroundImage = `url(${src})`));
      }
    }, { root: line, rootMargin: '0px 200px' });
    for (const b of line.children) seen.observe(b);
  }
  let seen = null;
  function close() {
    for (const node of [replay, replayButton]) node.classList.remove('on');
    seen?.disconnect();
    paintAbove();
  }
  replayButton.addEventListener('click', () => {
    if (replay.classList.contains('on')) return close();
    show($('about'), true);
    for (const node of [replay, replayButton]) node.classList.add('on');
    paintAbove();
    load();
  });
  $('shut').addEventListener('click', close);
  $('filter').addEventListener('click', () => {
    all = !all;
    show($('about'), true);
    load();
  });
  $('open').addEventListener('click', () => current && tell({ do: 'open', session: current.session, profile: current.profile }));
  const drag = (e) => {
    const r = $('shots').getBoundingClientRect();
    setCut(((e.clientX - r.left) / r.width) * 100);
  };
  $('shots').addEventListener('pointerdown', (e) => {
    if ($('about').contains(e.target) || !both()) return;
    $('shots').setPointerCapture(e.pointerId);
    drag(e);
  });
  $('shots').addEventListener('pointermove', (e) => $('shots').hasPointerCapture(e.pointerId) && drag(e));
})();
0;
