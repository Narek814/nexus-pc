// Nexus PC reel engine. A reel is data: reel(SPEC) builds the film from a list of scenes.
// Pure function of time (motion.js): window.seek(t) paints frame t. Grid: 120 bpm, 1 beat (u) = 0.5 s.
//
// SPEC = { lang: 'en'|'ru', scenes: [ { type, d, n?, tag?, pro?, l1, l2, fact?, mood?, ...opts }, ..., { type: 'end', d } ] }
// Scene types (each a real app screen, PC reaction, card, taps and sounds):
//   power  shut down (opts: timer = minutes → countdown on the PC)    sleep  sleep (opts: timer)
//   monitor  CPU/GPU/RAM/temperature live     touchpad  phone as mouse     keyboard  typing (opts: msg)
//   files  photo flies to the PC              rgb  lighting, Pro           auto  schedule → lock → sleep, Pro (opts: clock)
//   title  headline only (hook)               oldway  "the old way" steps, struck out (opts: steps[])
//   install  how-to opener: topic headline + "1 · Install Nexus PC" with the app icon; the phone comes in after it
//   step  a how-to step: n, caption l1/l2 (hi2: line 2 in cyan), taps on the phone (acts)
//   night  Night template saved: lights off, pause, sleep, Pro
//   sched  a schedule rule (opts: clock, from, hex, clockAt): at the clock the PC changes colour, Pro
// Scene options: movie / game (true | 'cont') paint a film or an abstract game on the monitor; dialog (true | 'cont')
// an update window until the PC restarts; heat, unlitUntil (beats), hum on a title; power: restart, cool.
// render {from, to, end?} a render progress window on the PC (100 % shows Done); values on any scene: the phone's
// monitor screen shows them; extraHits [[beat, sfx, opts]]. monitor: valuesTo + dropAt (load falls, PC calms).
// rgb: dim {at, ap} drags Brightness to 0 % and applies (lights out). title: bright (lights up), dark (lights out),
// asleep (PC asleep). quiz: choices[] pop at at[] (voice), a 3-2-1 on the monitor. files: pic 'cat' | 'doc'.
// bubble 'comment' | 'shout': l1/l2 in a speech bubble instead of the headline. count [[beat, n, label]] a counter on
// the monitor. walk {m}: footprints to the PC and back with metres. touchpad gesture 'scroll' | 'right' | 'drag'.
// monitor: valuesTo hotter than values = the load climbs. sched act 'off': Turn Off Lighting, the lights go out.
// profile: tap the Gaming profile on Home, 3 app windows open, banner. launch {row, app, kind}: ▶ in Apps.
// profile prof 1: the Developer card. sched unlit (colour act): dark until the clock. sched act 'profile': Run Profile, the Developer apps open. sched act 'shut': Shut Down PC, the PC powers off (unlit: lights already out).
// files batch n: n photos picked (counter banner), a stream flies to the PC, a grid lands. list items [{t, pro}]: checklist.
//   end  end card
// Any scene can carry acts: [{ at, tap:[x,y], card:[x,y,w,h], go:'screen', kind:'push'|'tab'|'fade'|'up', send }]:
// a tap on the phone, the tapped area enlarged on a card, and the screen it opens. own:false drops a type's own
// card and tap (its PC reaction stays, timed by tapAt). Screens: assets/screens/ (EN) and screens/ru/ (RU).
import * as M from './motion.js';

const { W, E, prog, lerp, clamp, springU, SPRING, font, layout, glyph, text, rrect, bump, mix, TAU, noise1 } = M;
export const C = { bg: '#07070B', cyan: '#00DCFF', violet: '#9B5CFF', white: '#FFFFFF', grey: '#8A8D99', dim: '#2A2C36', red: '#FF4D5E', orange: '#FF9A3C' };
const DISPLAY = 'Display', UI = 'UI';

const STR = {
  en: {
    store: 'Download on the App Store', bio: 'Link in bio', foot1: 'For Windows PCs', foot2: 'Works on your home network',
    shutIn: 'Shutting down in', sleepIn: 'Sleep in', locked: 'Locked', folder: 'Downloads\\Nexus PC', msg: 'Hello from my phone',
    install1: 'Install Nexus PC', install2: 'on your PC and iPhone', lightsOff: 'Lighting off',
    upd1: 'Updates are ready', upd2: 'Restart to finish installing', upd3: 'Restart now', schedAct: 'Set Lighting Color',
    rendering: 'Rendering', done: 'Done', bright: 'Brightness',
    offAct: 'Turn Off Lighting', apps: (n) => `${n} apps`, profStarted: (p, n) => `${p}: started ${n} of ${n}`, started: (a) => `Started: ${a}`,
    comment: 'Comment', shout: 'From the kitchen', meters: 'm', profiles: ['Gaming', 'Developer'],
    shutAct: 'Shut Down PC', profAct: 'Run Profile', files: (n) => `${n} files`, selected: (n) => `Selected: ${n}`,
  },
  ru: {
    store: 'Загрузите в App Store', bio: 'Ссылка в профиле', foot1: 'Для ПК с Windows', foot2: 'Работает в домашней сети',
    shutIn: 'Выключение через', sleepIn: 'Сон через', locked: 'Заблокировано', folder: 'Загрузки\\Nexus PC', msg: 'Привет с телефона',
    install1: 'Установи Nexus PC', install2: 'на ПК и iPhone', lightsOff: 'Подсветка выкл.',
    upd1: 'Обновления готовы', upd2: 'Перезагрузите, чтобы завершить', upd3: 'Перезагрузить', schedAct: 'Цвет подсветки',
    rendering: 'Рендеринг', done: 'Готово', bright: 'Яркость',
    offAct: 'Выключить подсветку', apps: (n) => `${n} прил.`, profStarted: (p, n) => `${p}: запущено ${n} из ${n}`, started: (a) => `Запущено: ${a}`,
    comment: 'Комментарий', shout: 'С кухни', meters: 'м', profiles: ['Игры', 'Разработка'],
    shutAct: 'Выключить ПК', profAct: 'Запустить профиль', files: (n) => `${n} файлов`, selected: (n) => `Выбрано: ${n}`,
  },
};

// ------------------------------------------------------------------ helpers
const ease = (u, a, b, f = E.outCubic) => f(prog(u, a, b));
function withAlpha(ctx, a, fn) { if (a <= 0.002) return; ctx.save(); ctx.globalAlpha *= clamp(a); fn(); ctx.restore(); }
function glow(ctx, x, y, r, color, a) {
  const g = ctx.createRadialGradient(x, y, 0, x, y, r);
  g.addColorStop(0, color); g.addColorStop(1, 'rgba(0,0,0,0)');
  ctx.save(); ctx.globalAlpha = a; ctx.fillStyle = g; ctx.fillRect(x - r, y - r, 2 * r, 2 * r); ctx.restore();
}
const rgba = (hex, a) => { const [r, g, b] = M.hexRgb(hex); return `rgba(${r},${g},${b},${a})`; };

// geometry (shared with reel 1)
const MON = { x: 195, y: 90, w: 482, h: 288 }, SCR = { x: 212, y: 107, w: 448, h: 248 };
const CASE = { x: 710, y: 125, w: 162, h: 287 };
const SW = 592, SH = 1280;          // phone screen still size
const NET = [[876, 392], [985, 470], [1010, 780], [812, 918]];
const X0 = 72;

// ------------------------------------------------------------------ scene behaviours
// Every time in a behaviour is in local beats (l = u - scene start). d = scene length.
function behaviour(s, S) {
  const b = typeBehaviour(s, S);
  if (s.movie) { const own = b.monitor, mv = moviePaint(s); b.monitor = (ctx, l, st) => { mv(ctx, l); if (own) own(ctx, l, st); }; }
  // a game on the monitor: the phone carries the numbers, so a monitor scene keeps the game clean (no rings on the PC)
  if (s.game) { const own = s.type === 'monitor' ? null : b.monitor, gp = gamePaint(s); b.monitor = (ctx, l, st) => { gp(ctx, l); if (own) own(ctx, l, st); }; }
  if (s.render) { const own = s.type === 'monitor' ? null : b.monitor, rp = renderPaint(s, S, b.renderEnd); b.monitor = (ctx, l, st) => { rp(ctx, l); if (own) own(ctx, l, st); }; }
  if (s.values && s.type !== 'monitor') { b.phone = (ctx) => ringsPaint(ctx, s.values); b.phoneOn = 'monitor'; }
  if (s.count) { const own = b.monitor, cp = countPaint(s); b.monitor = (ctx, l, st) => { if (own) own(ctx, l, st); cp(ctx, l); }; b.hits = [...(b.hits || []), ...s.count.map(([l, n], k) => [l, `count ${n}`, n === 0 ? 'bell' : 'pop', n === 0 ? { pitch: 'E6', gain: 0.6 } : { pitch: ['C5', 'D5', 'E5', 'G5', 'A5', 'C6', 'D6'][k % 7], gain: 0.6 }])]; }
  if (s.walk) { b.under = walkPaint(s, S); b.hits = [...(b.hits || []), ...[0.6, 1.4, 2.2, 3.0, 3.8, 4.6].filter((x) => x < s.d - 1).map((x) => [x, 'step', 'tok', { gain: 0.35 }])]; }
  if (s.extraHits) b.hits = [...(b.hits || []), ...s.extraHits.map(([l, sfx, o], k) => [l, `extra ${k + 1}`, sfx, o])];
  if (s.dialog) { const own = b.monitor, dp = dialogPaint(s, S, b.offAt); b.monitor = (ctx, l, st) => { if (own) own(ctx, l, st); dp(ctx, l); }; }
  if (s.own === false) { b.cards = []; b.taps = []; b.hits = (b.hits || []).filter((h) => !/^(card|tap)/.test(h[1])); }
  const a = actsOf(s);
  return { ...b, cards: [...(b.cards || []), ...a.cards], taps: [...(b.taps || []), ...a.taps], hits: [...(b.hits || []), ...a.hits], go: a.go };
}
// acts: taps on the phone (navigation unless send), the tapped area on a card, the screen that opens
function actsOf(s) {
  const r = { taps: [], cards: [], go: [], hits: [] };
  (s.acts || []).forEach((a, k) => {
    const at = a.at, lead = a.lead ?? 0.6;
    if (a.tap) { r.taps.push({ at, x: a.tap[0], y: a.tap[1], send: !!a.send }); r.hits.push([at, `tap ${k + 1}`, 'click']); }
    if (a.card) {
      r.cards.push({ at: at - lead, out: at + (a.hold ?? 0.5), rect: a.card, tx: a.tx ?? 40, ty: a.ty ?? 860, tw: a.tw ?? 640, press: a.tap ? at : null, tap: a.tap, still: a.still });
      r.hits.push([at - lead, `card ${k + 1}`, 'pop', { pitch: 'E5', gain: 0.55 }]);
    }
    if (a.go) r.go.push({ at: at + 0.15, to: a.go, kind: a.kind || 'push' });
  });
  return r;
}
function moviePaint(s) {
  const d = s.d, cont = s.movie === 'cont';
  return (ctx, l) => {          // a film playing: no title, no logo, just soft colour and a play bar
        const r = SCR, a = (cont ? (l >= 0 ? 1 : 0) : ease(l, -1, 0)) * (l <= d ? 1 : 0);
        withAlpha(ctx, a, () => {
          ctx.fillStyle = '#05060c'; ctx.fillRect(r.x, r.y, r.w, r.h);
          ctx.save(); ctx.beginPath(); ctx.rect(r.x, r.y + 22, r.w, r.h - 44); ctx.clip();
          glow(ctx, r.x + r.w * (0.35 + 0.1 * Math.sin(l * 0.3)), r.y + r.h * 0.55, 210, 'rgba(60,90,200,0.85)', 0.9);
          glow(ctx, r.x + r.w * (0.7 - 0.08 * Math.sin(l * 0.23)), r.y + r.h * 0.4, 160, 'rgba(220,120,60,0.7)', 0.8);
          glow(ctx, r.x + r.w * 0.5, r.y + r.h * 1.0, 260, 'rgba(10,10,20,0.9)', 1);
          ctx.restore();
          const by = r.y + r.h - 36, bx = r.x + 54, bw = r.w - 84, p = 0.62 + 0.012 * l;
          ctx.fillStyle = 'rgba(255,255,255,0.85)'; ctx.beginPath(); ctx.moveTo(r.x + 22, by - 8); ctx.lineTo(r.x + 22, by + 8); ctx.lineTo(r.x + 36, by); ctx.fill();
          rrect(ctx, bx, by - 3, bw, 6, 3); ctx.fillStyle = 'rgba(255,255,255,0.25)'; ctx.fill();
          rrect(ctx, bx, by - 3, bw * p, 6, 3); ctx.fillStyle = C.red; ctx.fill();
          ctx.fillStyle = C.white; ctx.beginPath(); ctx.arc(bx + bw * p, by, 7, 0, TAU); ctx.fill();
        });
      };
}
// an abstract game (no title, no logo, nothing from a real game): dusk sky, a scrolling grid floor, hills, a HUD
function gamePaint(s) {
  const d = s.d, cont = s.game === 'cont';
  return (ctx, l) => {
    const r = SCR, a = (cont ? (l >= 0 ? 1 : 0) : ease(l, -1, 0)) * (l <= d ? 1 : 0);
    withAlpha(ctx, a, () => {
      const hz = r.y + r.h * 0.56;
      const g = ctx.createLinearGradient(0, r.y, 0, hz); g.addColorStop(0, '#120a2a'); g.addColorStop(1, '#5a2a6e');
      ctx.fillStyle = g; ctx.fillRect(r.x, r.y, r.w, hz - r.y);
      ctx.fillStyle = '#0a0716'; ctx.fillRect(r.x, hz, r.w, r.y + r.h - hz);
      glow(ctx, r.x + r.w * 0.5, hz, 150, 'rgba(255,120,80,0.9)', 0.9);
      ctx.fillStyle = '#1a0f33'; ctx.beginPath(); ctx.moveTo(r.x, hz);
      for (let x = 0; x <= r.w; x += 16) ctx.lineTo(r.x + x, hz - 18 - 22 * Math.abs(Math.sin(x * 0.021 + 1.3)) - 10 * Math.sin(x * 0.07));
      ctx.lineTo(r.x + r.w, hz); ctx.fill();
      ctx.save(); ctx.beginPath(); ctx.rect(r.x, hz, r.w, r.h); ctx.clip();
      ctx.strokeStyle = 'rgba(0,220,255,0.55)'; ctx.lineWidth = 1.5;
      const cx = r.x + r.w / 2 + 30 * Math.sin(l * 0.4);
      for (let k = -9; k <= 9; k++) { ctx.beginPath(); ctx.moveTo(cx + k * 14, hz); ctx.lineTo(cx + k * 90, r.y + r.h); ctx.stroke(); }
      for (let k = 0; k < 7; k++) { const p = ((k + l * 1.6) % 7) / 7, y = hz + (r.y + r.h - hz) * p * p; ctx.beginPath(); ctx.moveTo(r.x, y); ctx.lineTo(r.x + r.w, y); ctx.stroke(); }
      ctx.restore();
      // HUD: crosshair, health bar, minimap (shapes only)
      const mx = r.x + r.w / 2, my = r.y + r.h * 0.45;
      ctx.strokeStyle = 'rgba(255,255,255,0.85)'; ctx.lineWidth = 2;
      [[-14, 0, -6, 0], [6, 0, 14, 0], [0, -14, 0, -6], [0, 6, 0, 14]].forEach(([a1, b1, a2, b2]) => { ctx.beginPath(); ctx.moveTo(mx + a1, my + b1); ctx.lineTo(mx + a2, my + b2); ctx.stroke(); });
      rrect(ctx, r.x + 16, r.y + r.h - 28, 120, 10, 5); ctx.fillStyle = 'rgba(255,255,255,0.2)'; ctx.fill();
      rrect(ctx, r.x + 16, r.y + r.h - 28, 120 * (0.72 + 0.06 * Math.sin(l * 0.7)), 10, 5); ctx.fillStyle = '#3CE07A'; ctx.fill();
      ctx.fillStyle = 'rgba(8,8,16,0.6)'; ctx.beginPath(); ctx.arc(r.x + r.w - 40, r.y + 40, 26, 0, TAU); ctx.fill();
      ctx.strokeStyle = 'rgba(0,220,255,0.7)'; ctx.stroke();
      ctx.fillStyle = C.red; ctx.beginPath(); ctx.arc(r.x + r.w - 40 + 12 * Math.sin(l * 0.5), r.y + 40 - 8 * Math.cos(l * 0.5), 3.5, 0, TAU); ctx.fill();
    });
  };
}
// an update window on the PC (plain, no OS logo), gone once the PC restarts (offAt)
function dialogPaint(s, S, offAt) {
  const d = s.d, cont = s.dialog === 'cont', until = offAt ?? d;
  return (ctx, l) => {
    const a = (cont ? (l >= 0 ? 1 : 0) : springU(l, 0.6, SPRING.snappy)) * (l < until ? 1 : 0);
    if (a <= 0.01) return;
    withAlpha(ctx, clamp(a), () => {
      const z = 0.85 + 0.15 * clamp(a), w = 330 * z, h = 150 * z, x = SCR.x + SCR.w / 2 - w / 2, y = SCR.y + 44;
      ctx.save(); ctx.shadowColor = 'rgba(0,0,0,0.6)'; ctx.shadowBlur = 24;
      rrect(ctx, x, y, w, h, 10); ctx.fillStyle = '#1d1f2a'; ctx.fill(); ctx.restore();
      ctx.strokeStyle = '#3a3d4c'; ctx.lineWidth = 1.5; rrect(ctx, x, y, w, h, 10); ctx.stroke();
      ctx.strokeStyle = C.cyan; ctx.lineWidth = 3; ctx.beginPath(); ctx.arc(x + 34 * z, y + 40 * z, 12 * z, 0.3, TAU - 0.6); ctx.stroke();
      text(ctx, S.upd1, x + 58 * z, y + 47 * z, font(21 * z, 700, UI), C.white);
      text(ctx, S.upd2, x + 22 * z, y + 84 * z, font(16 * z, 600, UI), '#a9adbd');
      rrect(ctx, x + w - 168 * z, y + h - 46 * z, 150 * z, 32 * z, 8 * z); ctx.fillStyle = C.cyan; ctx.fill();
      text(ctx, S.upd3, x + w - 93 * z, y + h - 24 * z, font(15 * z, 700, UI), '#04121A', 'center');
    });
  };
}
// a render window on the PC (plain, no app logo): progress from → to over the scene (or until end), 100 % = Done
function renderPaint(s, S, endAt) {
  const d = s.d, r0 = s.render.from ?? 0, r1 = s.render.to ?? 100, end = s.render.end ?? endAt ?? d;
  return (ctx, l) => {
    if (l < -0.3 || l > d + 0.3) return;
    const a = ease(l, -0.3, 0.2) * (1 - ease(l, d, d + 0.3));
    const p = Math.round(lerp(r0, r1, E.inOutSine(prog(l, 0, end))));
    withAlpha(ctx, a, () => {
      const x = SCR.x + 34, y = SCR.y + 46, w = SCR.w - 68, h = 150;
      ctx.save(); ctx.shadowColor = 'rgba(0,0,0,0.6)'; ctx.shadowBlur = 24; rrect(ctx, x, y, w, h, 10); ctx.fillStyle = '#1d1f2a'; ctx.fill(); ctx.restore();
      const done = p >= 100, dk = done ? 1 : 0;
      text(ctx, done ? S.done : S.rendering, x + 24, y + 46, font(24, 700, UI), done ? '#3CE07A' : C.white);
      text(ctx, `${p}%`, x + w - 24, y + 46, font(24, 700, UI), done ? '#3CE07A' : C.cyan, 'right');
      rrect(ctx, x + 24, y + 78, w - 48, 14, 7); ctx.fillStyle = '#2a2c36'; ctx.fill();
      rrect(ctx, x + 24, y + 78, (w - 48) * p / 100, 14, 7); ctx.fillStyle = done ? '#3CE07A' : C.cyan; ctx.fill();
      for (let k = 0; k < 8; k++) { ctx.fillStyle = k / 8 < p / 100 ? 'rgba(255,255,255,0.18)' : '#262833'; ctx.fillRect(x + 24 + k * ((w - 48) / 8) + 2, y + 108, (w - 48) / 8 - 4, 22); }
      if (dk) { ctx.strokeStyle = '#3CE07A'; ctx.lineWidth = 4; ctx.lineCap = 'round'; ctx.beginPath(); const cx = x + 24 + layout(ctx, S.done, font(24, 700, UI)).width + 26; ctx.moveTo(cx, y + 36); ctx.lineTo(cx + 7, y + 44); ctx.lineTo(cx + 20, y + 28); ctx.stroke(); }
    });
  };
}
// a drawn cat (a generic picture, nobody's meme): face, ears, eyes, whiskers on a warm gradient
function catPic(ctx, x, y, w, h) {
  ctx.save(); rrect(ctx, x, y, w, h, Math.min(w, h) * 0.08); ctx.clip();
  const g = ctx.createLinearGradient(x, y, x, y + h); g.addColorStop(0, '#FFB86B'); g.addColorStop(1, '#FF6FA0');
  ctx.fillStyle = g; ctx.fillRect(x, y, w, h);
  const cx = x + w / 2, cy = y + h * 0.58, r = h * 0.34;
  ctx.fillStyle = '#3A3550';
  [[-1], [1]].forEach(([sgn]) => { ctx.beginPath(); ctx.moveTo(cx + sgn * r * 0.95, cy - r * 0.35); ctx.lineTo(cx + sgn * r * 0.75, cy - r * 1.25); ctx.lineTo(cx + sgn * r * 0.2, cy - r * 0.85); ctx.fill(); });
  ctx.beginPath(); ctx.ellipse(cx, cy, r * 1.05, r * 0.88, 0, 0, TAU); ctx.fill();
  ctx.fillStyle = '#FFE27A'; [[-1], [1]].forEach(([sgn]) => { ctx.beginPath(); ctx.ellipse(cx + sgn * r * 0.4, cy - r * 0.12, r * 0.2, r * 0.24, 0, 0, TAU); ctx.fill(); });
  ctx.fillStyle = '#14121C'; [[-1], [1]].forEach(([sgn]) => { ctx.beginPath(); ctx.ellipse(cx + sgn * r * 0.4, cy - r * 0.12, r * 0.07, r * 0.2, 0, 0, TAU); ctx.fill(); });
  ctx.fillStyle = '#FF8FB1'; ctx.beginPath(); ctx.moveTo(cx - r * 0.1, cy + r * 0.2); ctx.lineTo(cx + r * 0.1, cy + r * 0.2); ctx.lineTo(cx, cy + r * 0.32); ctx.fill();
  ctx.strokeStyle = 'rgba(255,255,255,0.75)'; ctx.lineWidth = Math.max(1.5, r * 0.035);
  [-1, 1].forEach((sgn) => [-0.08, 0.08].forEach((dy) => { ctx.beginPath(); ctx.moveTo(cx + sgn * r * 0.3, cy + r * (0.32 + dy)); ctx.lineTo(cx + sgn * r * 1.15, cy + r * (0.26 + dy * 2.2)); ctx.stroke(); }));
  ctx.restore();
}
// a paper sheet (nothing readable): a heading bar, grey lines, a stamp
function docPic(ctx, x, y, w, h) {
  ctx.save(); rrect(ctx, x, y, w, h, Math.min(w, h) * 0.05); ctx.clip();
  ctx.fillStyle = '#F4F1EA'; ctx.fillRect(x, y, w, h);
  const m = w * 0.1; ctx.fillStyle = '#2B2D3A'; ctx.fillRect(x + m, y + h * 0.1, w * 0.45, h * 0.07);
  ctx.fillStyle = '#B9BCC8'; for (let k = 0; k < 6; k++) ctx.fillRect(x + m, y + h * (0.27 + k * 0.1), (w - 2 * m) * (k % 3 === 2 ? 0.6 : 1), h * 0.035);
  ctx.strokeStyle = '#00B8D9'; ctx.lineWidth = Math.max(2, w * 0.012); ctx.beginPath(); ctx.arc(x + w - m - h * 0.1, y + h * 0.8, h * 0.09, 0, TAU); ctx.stroke();
  ctx.restore();
}
const pic = (s) => (s.pic === 'cat' ? catPic : s.pic === 'doc' ? docPic : photo);
// the app's top banner (as in the screenshots: dark pill, violet → cyan rim), k = 0..1 entrance
function bannerPaint(ctx, msg, k) {
  if (k <= 0.01) return;
  const f = font(19, 600, UI), w = layout(ctx, msg, f).width + 60, h = 54, x = 296 - w / 2, y = 100 - (1 - clamp(k)) * 50;
  withAlpha(ctx, clamp(k), () => {
    rrect(ctx, x, y, w, h, 27); ctx.fillStyle = '#0B0B10'; ctx.fill();
    const g = ctx.createLinearGradient(x, 0, x + w, 0); g.addColorStop(0, '#9B5CFF'); g.addColorStop(1, '#00DCFF');
    ctx.strokeStyle = g; ctx.lineWidth = 2.5; ctx.stroke();
    text(ctx, msg, 296, y + 34, f, C.white, 'center');
  });
}
// the home screen's profile cards with apps in them (the screenshot has none yet)
function profPaint(ctx, counts, S) {
  [[50, counts[0]], [306, counts[1]]].forEach(([x, c]) => { ctx.fillStyle = '#17161C'; ctx.fillRect(x, 911, 180, 25); text(ctx, S.apps(c), x + 3, 928, font(15.5, 600, UI), '#8E8D93'); });
}
// a plain app window on the PC (shapes only, no logos): browser, music, chat or code
function appWin(ctx, x, y, w, h, kind, k, l) {
  withAlpha(ctx, clamp(k * 1.5), () => {
    const z = 0.82 + 0.18 * clamp(k, 0, 1.1);
    ctx.save(); ctx.translate(x + w / 2, y + h / 2); ctx.scale(z, z); ctx.translate(-w / 2, -h / 2);
    ctx.shadowColor = 'rgba(0,0,0,0.55)'; ctx.shadowBlur = 18; rrect(ctx, 0, 0, w, h, 9); ctx.fillStyle = '#1b1d28'; ctx.fill(); ctx.shadowColor = 'transparent';
    ctx.fillStyle = '#2a2d3b'; ctx.fillRect(0, 9, w, 13); rrect(ctx, 0, 0, w, 22, 9); ctx.fill();
    ['#FF5F57', '#FEBC2E', '#28C840'].forEach((c, i) => { ctx.fillStyle = c; ctx.beginPath(); ctx.arc(w - 14 - i * 14, 11, 3.5, 0, TAU); ctx.fill(); });
    const cx = 14, cy = 34, cw = w - 28, ch = h - 46;
    if (kind === 'music') {
      for (let i = 0; i < 14; i++) { const bh = ch * (0.25 + 0.6 * Math.abs(Math.sin(l * 3 + i * 0.9))) * 0.75; ctx.fillStyle = i % 2 ? C.cyan : C.violet; rrect(ctx, cx + i * (cw / 14) + 2, cy + ch * 0.8 - bh, cw / 14 - 5, bh, 3); ctx.fill(); }
      rrect(ctx, cx, cy + ch * 0.88, cw, 5, 3); ctx.fillStyle = '#3a3d4c'; ctx.fill(); rrect(ctx, cx, cy + ch * 0.88, cw * (0.3 + 0.02 * l), 5, 3); ctx.fillStyle = C.cyan; ctx.fill();
    } else if (kind === 'browser') {
      rrect(ctx, cx, cy, cw, 14, 7); ctx.fillStyle = '#2f3242'; ctx.fill();
      ctx.fillStyle = '#3a3e52'; ctx.fillRect(cx, cy + 24, cw * 0.62, ch - 30); ctx.fillStyle = '#2f3242'; ctx.fillRect(cx + cw * 0.66, cy + 24, cw * 0.34, (ch - 30) * 0.45); ctx.fillRect(cx + cw * 0.66, cy + 24 + (ch - 30) * 0.55, cw * 0.34, (ch - 30) * 0.45);
    } else if (kind === 'chat') {
      [[0, 0.55, '#2f3242'], [1, 0.45, C.violet], [2, 0.6, '#2f3242'], [3, 0.35, C.violet]].forEach(([r, ww, c]) => { ctx.fillStyle = c; rrect(ctx, r % 2 ? cx + cw * (1 - ww) : cx, cy + r * (ch / 4.2), cw * ww, ch / 5.6, 7); ctx.fill(); });
    } else {
      ['#9B5CFF', '#00DCFF', '#8a8d99', '#FF9A3C', '#00DCFF', '#8a8d99'].forEach((c, r) => { ctx.fillStyle = c; ctx.fillRect(cx + (r % 3) * 12, cy + r * (ch / 6.4), cw * [0.5, 0.7, 0.4, 0.6, 0.55, 0.3][r], 6); });
    }
    ctx.restore();
  });
}
function folderIcon(ctx, x, y, s) {
  ctx.save(); ctx.translate(x, y); ctx.scale(s, s);
  ctx.fillStyle = '#E9B949'; rrect(ctx, 0, 0, 26, 10, 3); ctx.fill(); rrect(ctx, 0, 6, 60, 44, 5); ctx.fillStyle = '#F6C85A'; ctx.fill(); ctx.restore();
}
function fileIcon(ctx, x, y) {
  ctx.fillStyle = '#E9ECF3'; ctx.beginPath(); ctx.moveTo(x, y); ctx.lineTo(x + 30, y); ctx.lineTo(x + 42, y + 12); ctx.lineTo(x + 42, y + 52); ctx.lineTo(x, y + 52); ctx.fill();
  ctx.fillStyle = C.cyan; ctx.fillRect(x + 8, y + 22, 26, 5); ctx.fillStyle = '#9fa3b3'; ctx.fillRect(x + 8, y + 32, 22, 4); ctx.fillRect(x + 8, y + 40, 18, 4);
}
// a photo with a per-index tint, so a grid of them does not look like one picture repeated
function photoN(ctx, x, y, w, h, i) {
  photo(ctx, x, y, w, h);
  const hues = ['rgba(0,220,255,0.18)', 'rgba(155,92,255,0.22)', 'rgba(255,154,60,0.2)', 'rgba(60,224,122,0.18)', 'rgba(255,77,154,0.18)'];
  ctx.fillStyle = hues[(i * 3) % 5]; rrect(ctx, x, y, w, h, Math.min(w, h) * 0.08); ctx.fill();
}
// files with batch = n: pick n photos (the app's picker takes up to 20), they leave for the PC in a stream, a grid lands
function batchBehaviour(s, S) {
  const d = s.d, n = s.batch, cardAt = 0.6, tapAt = s.tapAt ?? 1.4, p0 = tapAt + 0.5, p1 = p0 + 1.8, fly0 = p1 + 0.4, fly1 = Math.min(fly0 + 1.6, d - 1.6);
  const sel = (l) => Math.round(n * E.inOutCubic(prog(l, p0, p1)));
  const grid = (ctx, l, a) => withAlpha(ctx, a, () => {
    ctx.fillStyle = 'rgba(7,7,11,0.92)'; ctx.fillRect(0, 170, SW, 1000);
    for (let i = 0; i < n; i++) {
      const c = i % 4, r = Math.floor(i / 4), x = 26 + c * 137, y = 210 + r * 150;
      photoN(ctx, x, y, 128, 140, i);
      if (i < sel(l)) { ctx.fillStyle = C.cyan; ctx.beginPath(); ctx.arc(x + 108, y + 20, 14, 0, TAU); ctx.fill();
        ctx.strokeStyle = '#07070B'; ctx.lineWidth = 4; ctx.beginPath(); ctx.moveTo(x + 101, y + 20); ctx.lineTo(x + 106, y + 26); ctx.lineTo(x + 116, y + 14); ctx.stroke(); }
    }
  });
  const ticks = []; for (let k = 1; k <= 8; k++) ticks.push([p0 + (p1 - p0) * k / 8, 'photos selected', 'tick', { gain: 0.35 }]);
  return {
    screen: s.screen || 'files', pulses: [fly0], hiAt: tapAt,
    cards: [{ at: cardAt, out: tapAt + 0.4, still: 'files', rect: [38, 272, 524, 86], tx: 50, ty: 1060, tw: 720, press: tapAt }],
    taps: [{ at: tapAt, x: 172, y: 314 }],
    phone: (ctx, l) => {
      const a = ease(l, tapAt + 0.2, tapAt + 0.5) * (1 - ease(l, fly0 + 0.2, fly0 + 0.6));
      if (a > 0.01) grid(ctx, l, a);
      bannerPaint(ctx, S.selected(sel(l)), ease(l, p0, p0 + 0.3) * (1 - ease(l, fly0 + 0.2, fly0 + 0.6)));
    },
    hits: [[cardAt, 'card: Photos', 'pop', { pitch: 'E5', gain: 0.8 }], [tapAt, 'tap Photos', 'click'], ...ticks,
      [fly0 + 0.3, 'photos travel', 'whoosh', { len: 1.2, from: 700, to: 3200, gain: 0.6 }], [fly1, 'photos land on PC', 'bell', { pitch: 'E6', gain: 0.6 }]],
    monitor: (ctx, l) => {
      const a = 1 - ease(l, d - 0.4, d); if (l < fly0 + 0.4 || a <= 0) return;
      withAlpha(ctx, a, () => {
        ctx.fillStyle = 'rgba(6,6,12,0.75)'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
        const m = Math.min(n, Math.floor(n * prog(l, fly0 + 0.4, fly1)) + (l >= fly1 ? n : 0));
        for (let i = 0; i < Math.min(m, n); i++) { const c = i % 7, r = Math.floor(i / 7); photoN(ctx, SCR.x + 30 + c * 56, SCR.y + 22 + r * 50, 50, 42, i); }
        text(ctx, `${S.folder} · ${S.files(Math.min(m, n))}`, SCR.x + SCR.w / 2, SCR.y + 222, font(17, 700, UI), '#d8dbe6', 'center');
      });
    },
    world: (ctx, l) => {
      for (let j = 0; j < 6; j++) {
        const a0 = fly0 + j * 0.2, a1 = a0 + 1.0; if (l <= a0 || l >= a1 + 0.05) continue;
        const k = E.inOutCubic(prog(l, a0, a1)), [x, y] = netPoint(1 - k), sc = lerp(1, 0.5, k);
        ctx.save(); ctx.translate(x, y); ctx.rotate(0.2 * Math.sin(k * 6 + j)); ctx.shadowColor = rgba(C.cyan, 0.6); ctx.shadowBlur = 24;
        photoN(ctx, -60 * sc, -45 * sc, 120 * sc, 90 * sc, j); ctx.restore();
      }
    },
  };
}
// a checklist over the dimmed phone (Free vs Pro): items [{ t, pro }] pop at 0.5 + k * gap
function listBehaviour(s) {
  const d = s.d, items = s.items || [], gap = s.gap ?? 0.5;
  return {
    screen: s.screen || 'home', cards: [], taps: [], pulses: [],
    phoneDim: (l) => ease(l, -0.3, 0.4) * (1 - ease(l, d - 0.6, d)),
    hits: items.map((it, k) => [0.5 + k * gap, 'item', 'pop', { pitch: ['C5', 'D5', 'E5', 'G5', 'A5', 'C6'][k % 6], gain: 0.5 }]),
    world: (ctx, l) => {
      const out = E.inCubic(prog(l, d - 0.75, d - 0.38));
      items.forEach((it, k) => {
        const pk = springU(l, 0.5 + k * gap, SPRING.snappy); if (pk <= 0.01) return;
        const y = 800 + k * 152, x = X0 + (1 - clamp(pk)) * 60 - out * 80, col = it.pro ? C.violet : C.cyan;
        withAlpha(ctx, clamp(pk * 2) * (1 - out), () => {
          rrect(ctx, x, y, W - 2 * X0, 128, 34); ctx.fillStyle = 'rgba(20,21,32,0.94)'; ctx.fill(); ctx.strokeStyle = rgba(col, 0.6); ctx.lineWidth = 3; ctx.stroke();
          ctx.strokeStyle = col; ctx.lineWidth = 9; ctx.lineCap = 'round'; ctx.beginPath(); ctx.moveTo(x + 42, y + 66); ctx.lineTo(x + 62, y + 86); ctx.lineTo(x + 96, y + 44); ctx.stroke(); ctx.lineCap = 'butt';
          text(ctx, it.t, x + 132, y + 82, font(M.fitSize(ctx, it.t, 700, UI, W - 2 * X0 - 170, 54), 700, UI), C.white);
        });
      });
    },
  };
}
// touchpad gestures (as the app has them): two-finger scroll, two-finger tap = right click, hold to drag
function gestureBehaviour(s) {
  const d = s.d, g = s.gesture;
  const dot = (ctx, x, y, a, hold = 0) => withAlpha(ctx, a, () => {
    ctx.fillStyle = 'rgba(255,255,255,0.28)'; ctx.beginPath(); ctx.arc(x, y, 34 + 6 * hold, 0, TAU); ctx.fill();
    ctx.strokeStyle = hold > 0.05 ? rgba(C.cyan, 0.95) : 'rgba(255,255,255,0.7)'; ctx.lineWidth = 3 + 3 * hold; ctx.stroke();
  });
  const fade = (l) => ease(l, 0, 0.5) * (1 - ease(l, d - 0.3, d));
  if (g === 'scroll') {
    const sw = [[0.8, 1.8], [2.2, 3.2], [3.6, 4.6]].filter(([, b]) => b < d - 0.5);
    const sp = (l) => sw.reduce((acc, [a, b]) => acc + E.inOutCubic(prog(l, a, b)), 0);
    return {
      screen: s.screen || 'touchpad', cards: [], taps: [], pulses: sw.map(([a]) => a),
      hits: sw.map(([a], k) => [a, `scroll ${k + 1}`, 'whoosh', { len: 0.5, from: 1600, to: 600, gain: 0.45 }]),
      phone: (ctx, l) => {
        const cur = sw.find(([a, b]) => l >= a - 0.3 && l <= b + 0.25); if (!cur) return;
        const k = E.inOutCubic(prog(l, cur[0], cur[1])), a = ease(l, cur[0] - 0.3, cur[0]) * (1 - ease(l, cur[1], cur[1] + 0.25)), y = 580 - 300 * k;
        dot(ctx, 236, y, a); dot(ctx, 356, y + 12, a);
      },
      monitor: (ctx, l) => {
        const a = fade(l); if (a <= 0) return;
        const off = sp(l) * 120;
        withAlpha(ctx, a, () => {
          const x = SCR.x + 70, w = SCR.w - 140, y0 = SCR.y + 14, h = SCR.h - 34;
          ctx.fillStyle = '#E9ECF3'; ctx.fillRect(x, y0, w, h);
          ctx.save(); ctx.beginPath(); ctx.rect(x, y0, w, h); ctx.clip();
          for (let k = 0; k < 30; k++) { const y = y0 + 24 + k * 28 - off, hd = k % 6 === 0; ctx.fillStyle = hd ? '#2B2D3A' : '#B9BCC8'; ctx.fillRect(x + 22, y, (hd ? 0.5 : k % 3 === 2 ? 0.65 : 0.9) * (w - 44), hd ? 12 : 8); }
          ctx.restore();
          ctx.fillStyle = '#9fa3b3'; rrect(ctx, x + w - 9, y0 + 8 + off * 0.3, 5, 50, 3); ctx.fill();
        });
      },
    };
  }
  if (g === 'right') {
    const at = s.at ?? 1.4;
    return {
      screen: s.screen || 'touchpad', cards: [], taps: [], pulses: [at], hits: [[at, 'two-finger tap', 'click'], [at + 0.1, 'menu', 'pop', { pitch: 'D5', gain: 0.55 }]],
      phone: (ctx, l) => {
        if (l < at - 0.5 || l > at + 0.9) return;
        const a = ease(l, at - 0.5, at - 0.2) * (1 - ease(l, at + 0.4, at + 0.8));
        dot(ctx, 246, 420, a); dot(ctx, 346, 432, a); tap(ctx, 246, 420, l, at); tap(ctx, 346, 432, l, at);
      },
      monitor: (ctx, l) => {
        const a = fade(l); if (a <= 0) return;
        const cx = SCR.x + 150, cy = SCR.y + 60;
        withAlpha(ctx, a, () => {
          const mk = springU(l, at + 0.08, SPRING.snappy);
          if (mk > 0.01) withAlpha(ctx, clamp(mk * 2), () => {
            const w = 190, h = 150 * clamp(mk, 0, 1);
            ctx.save(); ctx.shadowColor = 'rgba(0,0,0,0.55)'; ctx.shadowBlur = 16; rrect(ctx, cx + 8, cy + 8, w, h, 9); ctx.fillStyle = '#262836'; ctx.fill(); ctx.restore();
            for (let k = 0; k < 4; k++) {
              const y = cy + 22 + k * 34; if (y + 20 > cy + 8 + h) break;
              if (k === 1) { rrect(ctx, cx + 14, y - 8, w - 12, 30, 7); ctx.fillStyle = rgba(C.cyan, 0.25); ctx.fill(); }
              ctx.fillStyle = k === 1 ? '#e8eaf2' : '#9fa3b3'; ctx.fillRect(cx + 28, y + 3, [92, 120, 76, 104][k], 9);
            }
          });
          cursor(ctx, cx, cy, 1 + 0.25 * bump(l, at, 0.3));
        });
      },
    };
  }
  const h0 = s.at ?? 0.8, m0 = h0 + 0.9, m1 = Math.min(m0 + 1.8, d - 0.9);
  const fk = (l) => E.inOutCubic(prog(l, m0, m1));
  return {
    screen: s.screen || 'touchpad', cards: [], taps: [], pulses: [h0],
    hits: [[h0 + 0.45, 'hold', 'tick'], [m0, 'drag', 'whoosh', { len: 0.7, from: 500, to: 1500, gain: 0.45 }], [m1, 'drop', 'pop', { pitch: 'E5', gain: 0.7 }]],
    phone: (ctx, l) => {
      if (l < h0 - 0.3 || l > m1 + 0.5) return;
      const a = ease(l, h0 - 0.3, h0) * (1 - ease(l, m1 + 0.1, m1 + 0.4)), k = fk(l);
      dot(ctx, lerp(160, 430, k), lerp(540, 300, k), a, ease(l, h0, h0 + 0.45));
    },
    monitor: (ctx, l) => {
      const a = fade(l); if (a <= 0) return;
      withAlpha(ctx, a, () => {
        const fx = SCR.x + SCR.w - 120, fy = SCR.y + 56;
        folderIcon(ctx, fx, fy, 1.3 + 0.2 * bump(l, m1, 0.4));
        const k = fk(l), x = lerp(SCR.x + 70, fx + 18, k), y = lerp(SCR.y + 140, fy + 8, k);
        const held = ease(l, h0, h0 + 0.45);
        if (l < m1 + 0.1) { ctx.save(); ctx.translate(x, y); ctx.scale(1 + 0.12 * held, 1 + 0.12 * held); fileIcon(ctx, 0, 0); ctx.restore(); }
        cursor(ctx, x + 24, y + 30, 1);
      });
    },
  };
}
// a big counter on the monitor: steps [[beat, n, label?]]; 0 turns green
function countPaint(s) {
  const st = s.count, d = s.d;
  return (ctx, l) => {
    let cur = null; st.forEach((x) => { if (l >= x[0]) cur = x; });
    if (!cur || l > d + 0.2) return;
    const k = springU(l, cur[0], SPRING.bouncy), a = 1 - ease(l, d - 0.3, d + 0.2), zero = cur[1] === 0;
    withAlpha(ctx, a, () => {
      ctx.fillStyle = 'rgba(6,6,12,0.7)'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
      ctx.save(); ctx.translate(SCR.x + SCR.w / 2, SCR.y + (cur[2] ? 150 : 175)); ctx.scale(clamp(k, 0, 1.3), clamp(k, 0, 1.3));
      text(ctx, `${cur[1]}`, 0, 0, font(150, 900, DISPLAY), zero ? '#3CE07A' : C.white, 'center'); ctx.restore();
      if (cur[2]) text(ctx, cur[2], SCR.x + SCR.w / 2, SCR.y + 214, font(24, 700, UI), zero ? '#3CE07A' : C.cyan, 'center', 1);
    });
  };
}
// the way to the PC and back on foot: footprints from the bottom left to the PC, then back, metres counting
function walkPaint(s, S) {
  const d = s.d, total = s.walk.m ?? 12;
  const A = [150, 1880], B = [110, 1250], Cc = [330, 620], Dd = [690, 450];
  const pt = (t) => { const m = 1 - t, f = (i) => m ** 3 * A[i] + 3 * m * m * t * B[i] + 3 * m * t * t * Cc[i] + t ** 3 * Dd[i]; return [f(0), f(1)]; };
  return (ctx, l) => {
    if (l < 0 || l > d + 0.5) return;
    const p = E.inOutSine(prog(l, 0.4, d - 1.0)), a = 1 - ease(l, d - 0.4, d + 0.3);
    const there = Math.min(1, p * 2), back = Math.max(0, p * 2 - 1);
    withAlpha(ctx, a, () => {
      const N = 26;
      for (let k = 0; k <= N; k++) {
        const t = k / N; if (t > there) break;
        const [x, y] = pt(t), [x2, y2] = pt(Math.min(1, t + 0.01)), ang = Math.atan2(y2 - y, x2 - x), side = k % 2 ? 1 : -1;
        const fadeBack = back > 0 && t > 1 - back ? 0.35 : 1;
        ctx.save(); ctx.translate(x - Math.sin(ang) * 14 * side, y + Math.cos(ang) * 14 * side); ctx.rotate(ang + Math.PI / 2);
        ctx.fillStyle = rgba(C.cyan, 0.55 * fadeBack); ctx.beginPath(); ctx.ellipse(0, 0, 8, 14, 0, 0, TAU); ctx.fill(); ctx.restore();
      }
      const [hx, hy] = pt(back > 0 ? 1 - back : there);
      glow(ctx, hx, hy, 60, rgba(C.cyan, 0.7), 1);
      const m = Math.round(total * p);
      text(ctx, `${m} ${S.meters}`, hx + 40, hy + 18, font(58, 900, DISPLAY), C.cyan);
    });
  };
}
// the RGB screen's brightness row redrawn at a value (0..100): label, track, knob (same geometry as the real screen)
function brightPaint(ctx, v, S) {
  ctx.fillStyle = '#1F1E20'; ctx.fillRect(50, 410, 230, 36); ctx.fillRect(50, 448, 498, 44);
  text(ctx, `${S.bright}: ${Math.round(v)}%`, 57, 436, font(18, 600, UI), '#E8E8EC');
  for (let k = 0; k < 19; k++) { ctx.fillStyle = '#4a494e'; ctx.beginPath(); ctx.arc(82 + k * 21.3, 482, 1.6, 0, TAU); ctx.fill(); }
  const x0 = 57, x1 = 535, kx = lerp(x0 + 28, x1 - 28, v / 100);
  rrect(ctx, x0, 464, x1 - x0, 8, 4); ctx.fillStyle = '#3a393d'; ctx.fill();
  rrect(ctx, x0, 464, Math.max(8, kx - x0), 8, 4); ctx.fillStyle = '#8F51FD'; ctx.fill();
  rrect(ctx, kx - 28, 452, 56, 36, 18); ctx.fillStyle = '#FFFFFF'; ctx.fill();
}
// the monitor screen's four rings redrawn with the scene's values (same geometry and colours as the real screen)
function ringsPaint(ctx, v) {
  const R = [[90, v.cpu, '#8F50FF', '%'], [227, v.gpu, '#00C2FF', '%'], [365, v.ram, '#FF2E51', '%'], [502, v.temp, '#FF8626', '°C']];
  R.forEach(([x, val, c, unit]) => {
    const y = 300;
    ctx.fillStyle = '#09080C'; ctx.beginPath(); ctx.arc(x, y, 57, 0, TAU); ctx.fill();
    ctx.lineWidth = 10; ctx.strokeStyle = '#17161C'; ctx.beginPath(); ctx.arc(x, y, 50, 0, TAU); ctx.stroke();
    ctx.save(); ctx.shadowColor = c; ctx.shadowBlur = 8; ctx.strokeStyle = c; ctx.lineCap = 'round';
    ctx.beginPath(); ctx.arc(x, y, 50, -Math.PI / 2, -Math.PI / 2 + TAU * Math.max(0.02, Math.min(val, 100) / 100)); ctx.stroke(); ctx.restore();
    text(ctx, `${val}${unit}`, x, y + 6, font(17, 700, UI), C.white, 'center');
  });
}
// the schedule rule on the phone: the time pill reads the scene's clock; the action is the lighting colour
function schedPaint(ctx, clock, S, act) {
  rrect(ctx, 441, 538, 97, 54, 27); ctx.fillStyle = '#363539'; ctx.fill();
  text(ctx, clock, 489.5, 575, font(30, 600, UI), C.white, 'center');
  ctx.fillStyle = '#272628'; ctx.fillRect(44, 952, 340, 48);
  text(ctx, act || S.schedAct, 55, 986, font(M.fitSize(ctx, act || S.schedAct, 700, UI, 330, 27), 700, UI), C.white);
}
function typeBehaviour(s, S) {
  const d = s.d;
  const none = { screen: s.screen, cards: [], taps: [], pulses: [], hits: [] };
  switch (s.type) {
    case 'power':
    case 'sleep': {
      const sleep = s.type === 'sleep', re = !!s.restart;
      const tapAt = s.tapAt ?? (s.timer ? 2.6 : 3.0);
      const act = s.timer ? d - 3.2 : tapAt + 0.15;       // the moment the PC goes dark
      const back = act + 2.2;                             // restart: the PC is back on
      const rect = s.rect || (sleep ? [30, 575, 260, 118] : re ? [302, 437, 260, 118] : [30, 437, 260, 118]);
      const tap = s.tap || (sleep ? [160, 633] : re ? [432, 496] : [160, 496]);
      const cardAt = s.cardAt ?? 1.2;
      const hits = [
        [cardAt, `card: ${s.type}`, 'pop', { pitch: 'E5', gain: 0.8 }],
        [tapAt, `tap ${s.type}`, 'click'],
        [act, sleep ? 'PC sleeps' : 'PC powers off', 'thud', sleep ? { pitch: 110, to: 45, gain: 0.6 } : { pitch: 140, to: 50, gain: 0.8 }],
        re ? [back, 'PC back on', 'bell', { pitch: 'A5', gain: 0.5 }] : [d + 0.2, 'PC wakes', 'blip', { pitch: 'A5', gain: 0.5 }],
      ];
      if (s.timer) for (let k = 0; k < 4; k++) hits.push([tapAt + 0.6 + k * ((act - tapAt - 0.9) / 4), 'timer tick', 'tick', { gain: 0.5 }]);
      return {
        screen: s.screen || 'home', hits,
        cards: [{ at: cardAt, out: d - 1.0, still: s.still || 'home', rect, tx: 48, ty: 1040, tw: 520, press: tapAt }],
        taps: [{ at: tapAt, x: tap[0], y: tap[1], send: true }],
        pulses: [],
        offAt: sleep ? null : act, hiAt: tapAt,
        state: (l) => {
          const k = ease(l, act, act + (sleep ? 1.2 : 0.5), E.inOutCubic) * (1 - ease(l, re ? back - 0.5 : d, re ? back : d + 0.7));
          const r = sleep ? { sleep: k } : { off: k };
          if (s.cool) r.heat = 1 - ease(l, act, act + 0.8);
          return r;
        },
        monitor: re ? (ctx, l) => {                      // restarting: a spinner on black, then the desktop again
          const a = ease(l, act + 0.9, act + 1.2) * (1 - ease(l, back - 0.1, back + 0.3));
          if (a <= 0) return;
          withAlpha(ctx, a, () => {
            ctx.fillStyle = '#040408'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
            for (let k = 0; k < 6; k++) {
              const ang = l * 5 - k * 0.42;
              ctx.fillStyle = rgba(C.cyan, 1 - k * 0.15);
              ctx.beginPath(); ctx.arc(SCR.x + SCR.w / 2 + 26 * Math.cos(ang), SCR.y + SCR.h / 2 + 26 * Math.sin(ang), 4.5, 0, TAU); ctx.fill();
            }
          });
        } : s.timer ? (ctx, l) => {
          const a = ease(l, tapAt + 0.3, tapAt + 0.7) * (1 - ease(l, act - 0.1, act + 0.2));
          if (a <= 0) return;
          const secs = Math.max(0, Math.round(s.timer * 60 * (1 - E.inQuad(prog(l, tapAt + 0.5, act - 0.15)))));
          const mm = String(Math.floor(secs / 60)).padStart(2, '0'), ss = String(secs % 60).padStart(2, '0');
          withAlpha(ctx, a, () => {
            ctx.fillStyle = 'rgba(6,6,12,0.72)'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
            text(ctx, sleep ? S.sleepIn : S.shutIn, SCR.x + SCR.w / 2, SCR.y + 78, font(24, 700, UI), '#c9ccd8', 'center', 1);
            text(ctx, `${mm}:${ss}`, SCR.x + SCR.w / 2, SCR.y + 170, font(92, 900, DISPLAY), sleep ? C.cyan : C.red, 'center');
            const pk = secs / (s.timer * 60);
            rrect(ctx, SCR.x + 84, SCR.y + 196, SCR.w - 168, 8, 4); ctx.fillStyle = '#2a2c36'; ctx.fill();
            rrect(ctx, SCR.x + 84, SCR.y + 196, (SCR.w - 168) * pk, 8, 4); ctx.fillStyle = sleep ? C.cyan : C.red; ctx.fill();
          });
        } : null,
      };
    }
    case 'monitor': {
      const v0 = s.values || { cpu: 5, gpu: 0, ram: 44, temp: 45 }, v1 = s.valuesTo, dropAt = s.dropAt ?? 3.0;
      const vAt = (l) => (v1 ? Object.fromEntries(Object.keys(v0).map((k) => [k, Math.round(lerp(v0[k], v1[k], ease(l, dropAt, dropAt + 1.2, E.inOutCubic)))])) : v0);
      const up = !!v1 && v1.temp > v0.temp;               // valuesTo hotter than values: the load climbs, the PC heats up
      return {
        renderEnd: dropAt,
        state: up ? (l) => ({ heat: ease(l, dropAt, dropAt + 1.4, E.inOutCubic) }) : s.calm || v1 ? (l) => ({ heat: 1 - ease(l, v1 ? dropAt : 1.8, v1 ? dropAt + 1.4 : 4.2, E.inOutCubic) }) : undefined,
        screen: s.screen || 'monitor', taps: [], pulses: [0.4],
        cards: [{ at: 1.0, out: d - 1.0, still: 'monitor', rect: [18, 228, 556, 166], tx: 40, ty: 1000, tw: 760 }],
        // values given: the phone shows them too (otherwise the real screenshot's own numbers stay)
        ...(s.values ? { phone: (ctx, l) => ringsPaint(ctx, vAt(l)), phoneOn: 'monitor', cardPaint: (ctx, l) => ringsPaint(ctx, vAt(l)) } : {}),
        hits: [[1.0, 'card: rings', 'pop', { pitch: 'G5', gain: 0.8 }], [2.4, 'GPU tag on PC', 'blip', { pitch: 'E6', gain: 0.7 }],
          ...(up ? [[dropAt, 'load climbs', 'whoosh', { len: 1.0, from: 300, to: 1600, gain: 0.5 }], [dropAt + 1.3, 'hot', 'tick']] : v1 ? [[dropAt, 'load drops', 'whoosh', { len: 0.8, from: 1400, to: 300, gain: 0.5 }], [dropAt + 1.3, 'idle', 'bell', { pitch: 'E6', gain: 0.5 }]] : [])],
        monitor: (ctx, l) => {
          const m = ease(l, 0.6, 1.6) * (1 - ease(l, d - 0.6, d));
          if (m <= 0) return;
          withAlpha(ctx, m, () => {
            const w = vAt(l), vals = [[w.cpu, C.violet, 'CPU'], [w.gpu, C.cyan, 'GPU'], [w.ram, C.red, 'RAM'], [w.temp, C.orange, 'GPU °C']];
            vals.forEach(([val, c, lab], i) => {
              const cx = SCR.x + 70 + i * 103, cy = SCR.y + 100, r = 34;
              const k = ease(l, 0.8 + i * 0.2, 2.2 + i * 0.2);
              ctx.fillStyle = 'rgba(8,8,14,0.75)'; ctx.beginPath(); ctx.arc(cx, cy, r + 14, 0, TAU); ctx.fill();
              ctx.lineWidth = 8; ctx.strokeStyle = '#2a2c36'; ctx.beginPath(); ctx.arc(cx, cy, r, 0, TAU); ctx.stroke();
              ctx.strokeStyle = c; ctx.lineCap = 'round'; ctx.beginPath(); ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + TAU * Math.max(0.02, (val / 100) * k)); ctx.stroke();
              text(ctx, i === 3 ? `${Math.round(val * k)}°` : `${Math.round(val * k)}%`, cx, cy + 8, font(22, 700, UI), C.white, 'center');
              text(ctx, lab, cx, cy + r + 34, font(15, 700, UI), '#b6b9c6', 'center', 1);
            });
          });
        },
        world: (ctx, l) => {
          const gt = springU(l, 2.4, SPRING.snappy) * (1 - ease(l, d - 0.6, d));
          if (gt <= 0.01) return;
          withAlpha(ctx, clamp(gt), () => {
            const x = 888 + (1 - gt) * 30, y = 182;
            text(ctx, 'GPU', x, y, font(22, 700, UI), C.orange, 'left', 2);
            text(ctx, `${vAt(l).temp} °C`, x, y + 44, font(44, 700, UI), C.orange);
            ctx.strokeStyle = rgba(C.orange, 0.7); ctx.lineWidth = 2; ctx.beginPath(); ctx.moveTo(x - 6, y + 52); ctx.lineTo(CASE.x + CASE.w - 30, 230); ctx.stroke();
          });
        },
      };
    }
    case 'touchpad': {
      if (s.gesture) return gestureBehaviour(s);
      const t1 = Math.min(1.2, d * 0.35), t2 = Math.min(2.2, d * 0.65);
      const finger = (l) => {
        const k = prog(l, 0.3, d - 0.4);
        return [0.5 + 0.32 * Math.sin(k * TAU * 0.9 + 0.4) + 0.05 * noise1(l * 2, 4), 0.45 + 0.28 * Math.sin(k * TAU * 1.4) + 0.05 * noise1(l * 2, 9)];
      };
      return {
        screen: s.screen || 'touchpad', cards: [], taps: [], pulses: [t1, t2],
        hits: [[t1, 'touch', 'tick'], [t2, 'touch', 'tick']],
        monitor: (ctx, l) => {
          if (l < -0.2 || l > d + 0.2) return;
          const a = ease(l, 0, 0.5) * (1 - ease(l, d - 0.3, d));
          const pos = (x) => { const [fx, fy] = finger(x); return [SCR.x + 60 + fx * (SCR.w - 120), SCR.y + 30 + fy * (SCR.h - 80)]; };
          for (let k = 6; k >= 1; k--) {
            const [tx, ty] = pos(l - k * 0.07);
            ctx.fillStyle = rgba(C.cyan, 0.22 * (1 - k / 7) * a);
            ctx.beginPath(); ctx.arc(tx, ty, 7 - k * 0.6, 0, TAU); ctx.fill();
          }
          const [cx, cy] = pos(l);
          withAlpha(ctx, a, () => cursor(ctx, cx, cy, 1 + 0.25 * bump(l, t1, 0.3) + 0.25 * bump(l, t2, 0.3)));
        },
        phone: (ctx, l) => {
          if (l < 0 || l > d) return;
          const [fx, fy] = finger(l);
          const a = ease(l, 0.2, 0.6) * (1 - ease(l, d - 0.5, d - 0.1));
          const x = 40 + fx * 500, y = 120 + fy * 560;
          withAlpha(ctx, a, () => {
            ctx.fillStyle = 'rgba(255,255,255,0.28)'; ctx.beginPath(); ctx.arc(x, y, 34, 0, TAU); ctx.fill();
            ctx.strokeStyle = 'rgba(255,255,255,0.7)'; ctx.lineWidth = 3; ctx.stroke();
          });
          [t1, t2].forEach((b) => tap(ctx, x, y, l, b));
        },
      };
    }
    case 'keyboard': {
      const msg = s.msg || S.msg;
      const w0 = 0.25, ty0 = 0.7, ty1 = Math.min(d - 0.6, 2.5);
      return {
        screen: s.screen || 'keyboard', cards: [], taps: [], pulses: [ty0, ty0 + 0.8],
        hits: [[w0, 'window on PC', 'pop', { pitch: 'D5', gain: 0.6 }], [ty0, 'typing', 'type', { len: (ty1 - ty0) * 0.5, gain: 0.9 }]],
        monitor: (ctx, l) => {
          const wk = springU(l, w0, SPRING.snappy) * (1 - ease(l, d - 0.4, d));
          if (wk <= 0.01) return;
          const ww = 380 * (0.7 + 0.3 * wk), wh = 130 * (0.7 + 0.3 * wk), wx = SCR.x + SCR.w / 2 - ww / 2, wy = SCR.y + 40;
          withAlpha(ctx, clamp(wk), () => {
            rrect(ctx, wx, wy, ww, wh, 8); ctx.fillStyle = '#E9ECF3'; ctx.fill();
            ctx.fillStyle = '#C9CEDA'; ctx.fillRect(wx, wy, ww, 22);
            ['#FF5F57', '#FEBC2E', '#28C840'].forEach((c, i) => { ctx.fillStyle = c; ctx.beginPath(); ctx.arc(wx + ww - 16 - i * 16, wy + 11, 4, 0, TAU); ctx.fill(); });
            const n = Math.floor(msg.length * prog(l, ty0, ty1));
            const caret = Math.floor(l * 2) % 2 === 0 || n < msg.length ? '|' : '';
            const f = font(M.fitSize(ctx, msg + '|', 700, UI, ww - 36, 34 * (0.7 + 0.3 * wk)), 700, UI);
            text(ctx, msg.slice(0, n) + caret, wx + 18, wy + 84, f, '#14151c');
          });
        },
        phone: (ctx, l) => {
          if (l < 0 || l > d) return;
          const n = Math.floor(19 * prog(l, ty0, ty1));
          if (n > 0 && l < ty1) {
            const kx = 40 + ((n * 97) % 512), ky = 900 + ((n * 53) % 3) * 82;
            ctx.fillStyle = 'rgba(255,255,255,0.22)'; rrect(ctx, kx - 26, ky - 40, 52, 76, 10); ctx.fill();
          }
        },
      };
    }
    case 'files': {
      if (s.batch) return batchBehaviour(s, S);
      const cardAt = 0.8, tapAt = s.tapAt ?? 2.0, fly0 = s.flyAt ?? tapAt + 0.2, fly1 = Math.min(fly0 + 1.4, d - 1.6);
      const pickAt = fly0 - 1.1;
      return {
        screen: s.screen || 'files', pulses: s.pick ? [fly0] : [],
        cards: [{ at: cardAt, out: d - 1.0, still: 'files', rect: [38, 272, 524, 86], tx: 50, ty: 1060, tw: 720, press: tapAt }],
        taps: [{ at: tapAt, x: 172, y: 314 }],
        // the picked photo shows on the phone, then leaves for the PC (a generic picture, never a user file)
        phone: s.pick ? (ctx, l) => {
          const k = springU(l, pickAt, SPRING.bouncy) * (1 - ease(l, fly0 - 0.1, fly0 + 0.25));
          if (k <= 0.01) return;
          withAlpha(ctx, clamp(k), () => {
            const w = 330 * clamp(k, 0, 1.1), h = 240 * clamp(k, 0, 1.1);
            ctx.save(); ctx.shadowColor = 'rgba(0,0,0,0.6)'; ctx.shadowBlur = 30; pic(s)(ctx, 296 - w / 2, 660 - h / 2, w, h); ctx.restore();
            ctx.strokeStyle = C.cyan; ctx.lineWidth = 5; rrect(ctx, 296 - w / 2 - 6, 660 - h / 2 - 6, w + 12, h + 12, 22); ctx.stroke();
          });
        } : null,
        hits: [[cardAt, 'card: Photos', 'pop', { pitch: 'E5', gain: 0.8 }], [tapAt, 'tap Photos', 'click'], ...(s.pick ? [[pickAt, 'photo picked', 'tick']] : []),
          [fly0 + 0.6, 'photo travels', 'whoosh', { len: 0.6, from: 900, to: 3000, gain: 0.6 }], [fly1, 'photo lands on PC', 'bell', { pitch: 'E6', gain: 0.6 }]],
        monitor: (ctx, l) => {
          const pk = springU(l, fly1, SPRING.bouncy) * (1 - ease(l, d - 0.4, d));
          if (pk <= 0.01) return;
          withAlpha(ctx, clamp(pk), () => {
            const pw = 200 * pk, ph = 140 * pk;
            pic(s)(ctx, SCR.x + SCR.w / 2 - pw / 2, SCR.y + 40 + (1 - pk) * 40, pw, ph);
            if (pk > 0.6) text(ctx, S.folder, SCR.x + SCR.w / 2, SCR.y + 212, font(17, 700, UI), '#d8dbe6', 'center');
          });
        },
        world: (ctx, l) => {
          if (l <= fly0 || l >= fly1 + 0.1) return;
          const k = E.inOutCubic(prog(l, fly0, fly1));
          const [x, y] = netPoint(1 - k);
          const sc = lerp(1, 0.55, k), w = 170 * sc, h = 120 * sc;
          ctx.save(); ctx.translate(x, y); ctx.rotate(0.15 * Math.sin(k * 6));
          ctx.shadowColor = rgba(C.cyan, 0.6); ctx.shadowBlur = 30;
          pic(s)(ctx, -w / 2, -h / 2, w, h); ctx.restore();
        },
      };
    }
    case 'rgb': {
      if (s.dim) {                                       // drag Brightness 100 → 0 %, then Apply: the lights go out
        const a0 = s.dim.at ?? 1.0, a1 = a0 + 1.3, ap = s.dim.ap ?? a1 + 0.7;
        const val = (l) => 100 * (1 - E.inOutCubic(prog(l, a0, a1)));
        const kx = (l) => lerp(57 + 28, 535 - 28, val(l) / 100);
        return {
          screen: s.screen || 'rgb', pulses: [],
          taps: [{ at: ap, x: 296, y: 694, send: true }],
          cards: [{ at: a0 - 0.9, out: d - 0.8, still: 'rgb', rect: [30, 340, 532, 400], tx: 60, ty: 900, tw: 620, press: ap }],
          hits: [[a0 - 0.9, 'card: brightness', 'pop', { pitch: 'G5', gain: 0.8 }], [a0, 'drag', 'whoosh', { len: 0.65, from: 1800, to: 400, gain: 0.45 }],
            [ap, 'tap Apply', 'click'], [ap + 0.15, 'lights off', 'thud', { pitch: 120, to: 60, gain: 0.5 }]],
          phone: (ctx, l) => { brightPaint(ctx, val(l), S); if (l > a0 - 0.3 && l < a1 + 0.3) { ctx.fillStyle = 'rgba(255,255,255,0.3)'; ctx.beginPath(); ctx.arc(kx(l), 470, 34, 0, TAU); ctx.fill(); } },
          phoneOn: 'rgb',
          cardPaint: (ctx, l) => brightPaint(ctx, val(l), S),
          state: (l) => ({ violet: 1, unlit: ease(l, ap + 0.1, ap + 0.9, E.inOutCubic) }),
          backGlow: (l) => 0.8 * (1 - ease(l, ap + 0.1, ap + 0.9)),
        };
      }
      if (s.colors) {                                    // [{ at, hex }]: pick (tap the colour dot), then Apply 0.8 beat later
        const cs = s.colors.map((c) => ({ ...c, ap: c.at + 0.8 }));
        const hits = [], taps = [], cards = [];
        cs.forEach((c, k) => {
          taps.push({ at: c.at, x: 514, y: 374, send: false }, { at: c.ap, x: 296, y: 694, send: true });
          hits.push([c.at, `pick ${k + 1}`, 'tick'], [c.ap, `apply ${k + 1}`, 'click'], [c.ap + 0.15, 'lights change', 'blip', { pitch: ['B5', 'D6', 'F#6'][k % 3], gain: 0.6 }]);
        });
        cards.push({ at: cs[0].at - 0.9, out: d - 0.8, still: 'rgb', rect: [30, 340, 532, 400], tx: 60, ty: 900, tw: 620, press: null });
        const pickedAt = (l) => { let h = null; cs.forEach((c) => { if (l >= c.at) h = c.hex; }); return h; };
        return {
          screen: s.screen || 'rgb', pulses: [], taps, hits, cards,
          phone: (ctx, l) => { const h = pickedAt(l); if (h) { ctx.fillStyle = h; ctx.beginPath(); ctx.arc(514, 374, 14, 0, TAU); ctx.fill(); } },
          cardPaint: (ctx, l) => { const h = pickedAt(l); if (h) { ctx.fillStyle = h; ctx.beginPath(); ctx.arc(514, 374, 14, 0, TAU); ctx.fill(); } },
          state: (l) => {
            let prev = C.violet, cur = null, k = 0;
            cs.forEach((c) => { if (l >= c.ap) { prev = cur || prev; cur = c.hex; k = ease(l, c.ap + 0.05, c.ap + 0.6, E.inOutCubic); } });
            return cur ? { tint: mix(prev, cur, k), tintK: 1 } : {};
          },
          backGlow: (l) => (l >= cs[0].ap ? 0.8 : 0) * (1 - ease(l, d + 2, d + 6)),
        };
      }
      const tapAt = s.tapAt ?? 1.8, cardAt = s.cardAt ?? tapAt - 1.2;
      return {
        screen: s.screen || 'rgb', pulses: [], factViolet: tapAt,
        cards: [{ at: cardAt, out: d - 1.0, still: 'rgb', rect: [50, 642, 492, 104], tx: 50, ty: 1080, tw: 640, press: tapAt }],
        taps: [{ at: tapAt, x: 296, y: 694, send: true }],
        hits: [[cardAt, 'card: Apply', 'pop', { pitch: 'G5', gain: 0.8 }], [tapAt, 'tap Apply', 'click'], [tapAt + 0.15, 'lights on', 'blip', { pitch: 'B5', gain: 0.6 }]],
        state: (l) => ({ violet: ease(l, tapAt + 0.1, tapAt + 1.0, E.inOutCubic) }),
        backGlow: (l) => ease(l, tapAt + 0.1, tapAt + 1.0, E.inOutCubic) * (1 - ease(l, d + 2, d + 6)),
      };
    }
    case 'auto': {
      const cardAt = 0.8, clockAt = 2.0, phoneOff = 3.6, lock = 4.4, sleepAt = Math.min(6.0, d - 1.5);
      const clockStr = s.clock || '23:00';
      return {
        screen: 'auto', taps: [], pulses: [clockAt - 0.6],
        cards: [{ at: cardAt, out: d - 1.1, still: 'auto', rect: [22, 436, 548, 258], tx: 40, ty: 980, tw: 700 }],
        hits: [[cardAt, 'card: schedule', 'pop', { pitch: 'E5', gain: 0.8 }], [clockAt, `${clockStr} on PC`, 'tick'],
          [phoneOff, 'phone screen off', 'click', { gain: 0.6 }], [lock, 'PC locks', 'blip', { pitch: 'C6', gain: 0.6 }],
          [sleepAt, 'PC sleeps', 'thud', { pitch: 110, to: 45, gain: 0.5 }]],
        state: (l) => ({ sleep: ease(l, sleepAt, sleepAt + 1.2, E.inOutCubic) * (1 - ease(l, d - 0.2, d + 0.8)) }),
        phoneDark: (l) => ease(l, phoneOff, phoneOff + 0.35, E.inCubic) * (1 - ease(l, d - 0.1, d + 0.6)),
        monitor: (ctx, l) => {
          const ck = ease(l, clockAt, clockAt + 0.6) * (1 - ease(l, d - 0.4, d));
          if (ck <= 0) return;
          withAlpha(ctx, ck, () => {
            const L = ease(l, lock, lock + 0.5);
            ctx.fillStyle = `rgba(6,6,12,${0.55 + 0.35 * L})`; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
            text(ctx, clockStr, SCR.x + SCR.w / 2, SCR.y + 128 - L * 22, font(78, 900, DISPLAY), C.white, 'center');
            if (L > 0) withAlpha(ctx, L, () => { padlock(ctx, SCR.x + SCR.w / 2, SCR.y + 176, 1); text(ctx, S.locked, SCR.x + SCR.w / 2, SCR.y + 226, font(16, 700, UI), '#c9ccd8', 'center', 1); });
          });
        },
      };
    }
    case 'sched': {
      const cardAt = 0.8, clockAt = s.clockAt ?? 3.0, from = s.from || '18:59', to = s.clock || '19:00', hex = s.hex || '#FF4D9A';
      const off = s.act === 'off', shut = s.act === 'shut', prof = s.act === 'profile', act = prof ? S.profAct : shut ? S.shutAct : off ? S.offAct : S.schedAct;
      const open = [0, 1, 2].map((k) => clockAt + 0.6 + k * 0.4), kinds = ['code', 'browser', 'chat'];   // profile: the Developer apps open   // off: the real "Turn Off Lighting" action
      return {
        screen: s.screen || 'auto', taps: [], pulses: [clockAt],
        cards: [{ at: cardAt, out: d - 1.0, still: 'auto', rect: [22, 436, 548, 258], tx: 40, ty: 980, tw: 700 }],
        phone: (ctx) => schedPaint(ctx, to, S, act), phoneOn: 'auto', cardPaint: (ctx) => schedPaint(ctx, to, S, act),
        hits: [[cardAt, 'card: schedule', 'pop', { pitch: 'E5', gain: 0.8 }], [clockAt, `${to} on PC`, 'tick'],
          ...(prof ? open.map((a, k) => [a, `app ${k + 1} opens`, 'pop', { pitch: ['C5', 'E5', 'G5'][k], gain: 0.6 }]) : []),
          prof ? [clockAt + 0.15, 'profile runs', 'blip', { pitch: 'D6', gain: 0.6 }] : shut ? [clockAt + 0.15, 'PC powers off', 'thud', { pitch: 140, to: 50, gain: 0.8 }]
          : off ? [clockAt + 0.15, 'lights off', 'thud', { pitch: 120, to: 60, gain: 0.5 }] : [clockAt + 0.15, 'lights change', 'blip', { pitch: 'D6', gain: 0.6 }]],
        state: prof ? null : shut ? (l) => ({ violet: 1, unlit: s.unlit ? 1 : 0, off: ease(l, clockAt + 0.2, clockAt + 0.7, E.inOutCubic) })
          : off ? (l) => ({ violet: 1, unlit: ease(l, clockAt + 0.1, clockAt + 0.9, E.inOutCubic) })
          : (l) => ({ ...(s.unlit ? { unlit: 1 - ease(l, clockAt + 0.1, clockAt + 0.8, E.inOutCubic) } : {}),   // unlit: lights come on at the clock
            ...(l >= clockAt + 0.1 ? { tint: hex, tintK: ease(l, clockAt + 0.1, clockAt + 0.8, E.inOutCubic) } : {}) }),
        backGlow: prof ? null : shut ? (l) => (s.unlit ? 0 : 0.8 * (1 - ease(l, clockAt + 0.1, clockAt + 0.9)))
          : off ? (l) => 0.8 * (1 - ease(l, clockAt + 0.1, clockAt + 0.9)) : (l) => ease(l, clockAt + 0.1, clockAt + 0.8) * 0.8 * (1 - ease(l, d + 2, d + 6)),
        monitor: (ctx, l) => {
          if (prof) open.forEach((a, k) => { const kk = springU(l, a, SPRING.snappy) * (1 - ease(l, d - 0.4, d)); if (kk > 0.01) appWin(ctx, SCR.x + 22 + k * 74, SCR.y + 18 + k * 30, 260, 150, kinds[k], kk, l); });
          const ck = ease(l, 0.5, 1.0) * (1 - ease(l, prof ? clockAt + 0.4 : d - 0.4, prof ? clockAt + 0.8 : d));
          if (ck <= 0) return;
          withAlpha(ctx, ck, () => {
            ctx.fillStyle = 'rgba(6,6,12,0.55)'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
            const sw = ease(l, clockAt - 0.2, clockAt + 0.2), cy = SCR.y + 148;
            withAlpha(ctx, 1 - sw, () => text(ctx, from, SCR.x + SCR.w / 2, cy - sw * 30, font(78, 900, DISPLAY), C.white, 'center'));
            withAlpha(ctx, sw, () => text(ctx, to, SCR.x + SCR.w / 2, cy + (1 - sw) * 30, font(78, 900, DISPLAY), hex, 'center'));
          });
        },
      };
    }
    case 'night': {
      // the Night template: at 23:30 the lighting goes off, after a pause the PC sleeps; the phone is off by then
      // lightsAt / sleepAt may be pinned to the voice ("@lights|3", "@asleep|4.5")
      const saveAt = s.tapAt ?? 1.0, phoneOff = saveAt + 0.9, clockAt = saveAt + 0.5, lightsAt = s.lightsAt ?? clockAt + 1.0;
      const sleepAt = s.sleepAt ?? Math.min(lightsAt + 1.8, d - 1.4), clock2 = Math.max(lightsAt + 0.6, sleepAt - 0.7);
      return {
        screen: s.screen || 'auto_night', taps: [], cards: [], pulses: [saveAt],
        hits: [[clockAt, '23:30 on PC', 'tick'], [phoneOff, 'phone screen off', 'click', { gain: 0.6 }],
          [lightsAt, 'lighting off', 'blip', { pitch: 'E5', gain: 0.5 }], [clock2, 'clock 00:00', 'tick', { gain: 0.6 }],
          [sleepAt, 'PC sleeps', 'thud', { pitch: 110, to: 45, gain: 0.5 }]],
        state: (l) => ({
          unlit: ease(l, lightsAt, lightsAt + 0.6, E.inOutCubic) * (1 - ease(l, d - 0.2, d + 0.8)),
          sleep: ease(l, sleepAt, sleepAt + 1.2, E.inOutCubic) * (1 - ease(l, d - 0.2, d + 0.8)),
        }),
        phoneDark: (l) => ease(l, phoneOff, phoneOff + 0.35, E.inCubic) * (1 - ease(l, d - 0.1, d + 0.6)),
        monitor: (ctx, l) => {
          const ck = ease(l, clockAt, clockAt + 0.5) * (1 - ease(l, d - 0.4, d));
          if (ck <= 0) return;
          withAlpha(ctx, ck, () => {
            ctx.fillStyle = 'rgba(6,6,12,0.62)'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
            const sw = ease(l, clock2 - 0.2, clock2 + 0.2);
            const cy = SCR.y + 132;
            withAlpha(ctx, 1 - sw, () => text(ctx, '23:30', SCR.x + SCR.w / 2, cy - sw * 30, font(78, 900, DISPLAY), C.white, 'center'));
            withAlpha(ctx, sw, () => text(ctx, '00:00', SCR.x + SCR.w / 2, cy + (1 - sw) * 30, font(78, 900, DISPLAY), C.white, 'center'));
            const lk = ease(l, lightsAt, lightsAt + 0.4);
            if (lk > 0) withAlpha(ctx, lk, () => text(ctx, S.lightsOff, SCR.x + SCR.w / 2, SCR.y + 196, font(22, 700, UI), '#c9ccd8', 'center', 1));
          });
        },
      };
    }
    case 'install': {
      // installAt: the beat the narrator says "Install" (after the topic line); the icon shows up just before it
      const a = s.installAt ?? 0, showAt = Math.max(0.2, a - 0.5);
      const ringAt = a + 0.35, popAt = a + 1.5, sendAt = a + 1.75, landAt = a + 2.7;
      return {
        // hookScreen: while the topic line is said the phone shows the feature's screen, then drops out for the install
        ...none, screen: s.hookScreen || s.screen || 'home', hookOut: s.hookScreen ? showAt : null,
        install: { showAt, ringAt, popAt, sendAt, landAt }, trayAt: landAt,
        hits: [[ringAt, 'download', 'tick', { gain: 0.5 }], [popAt, 'installed', 'pop', { pitch: 'E5', gain: 0.8 }],
          [sendAt, 'to the PC', 'whoosh', { len: 0.5, from: 800, to: 2800, gain: 0.5 }], [landAt, 'Nexus PC on the PC', 'bell', { pitch: 'A5', gain: 0.5 }]],
        world: (ctx, l) => {
          const k = prog(l, sendAt, landAt);
          if (k <= 0 || k >= 1) return;
          const e = E.inOutSine(k), a = [X0 + 125, 1055], c = [1010, 860], b = [800, 330];
          const x = (1 - e) ** 2 * a[0] + 2 * (1 - e) * e * c[0] + e * e * b[0], y = (1 - e) ** 2 * a[1] + 2 * (1 - e) * e * c[1] + e * e * b[1];
          glow(ctx, x, y, 40, rgba(C.cyan, 0.9), 1 - k * 0.4);
          ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(x, y, 6, 0, TAU); ctx.fill();
        },
      };
    }
    case 'profile': {                                   // tap a profile on Home: its apps open on the PC, the banner counts them
      const cardAt = s.cardAt ?? 0.6, tapAt = s.tapAt ?? 1.8, n = s.apps ?? 3, open = [0, 1, 2].map((k) => tapAt + 0.5 + k * 0.4);
      const p = s.prof ?? 0, counts = p ? [3, n] : [n, 2];   // prof 1: the Developer card
      const kinds = p ? ['code', 'browser', 'chat'] : ['browser', 'music', 'chat'];
      return {
        screen: 'home', hiAt: tapAt,
        cards: [{ at: cardAt, out: d - 1.0, still: 'home', rect: [24, 806, 544, 156], tx: 40, ty: 1040, tw: 700, press: tapAt }],
        taps: [{ at: tapAt, x: p ? 406 : 150, y: 885, send: true }],
        phone: (ctx, l) => { profPaint(ctx, counts, S); bannerPaint(ctx, S.profStarted(S.profiles[p], n), springU(l, open[2] + 0.1, SPRING.snappy) * (1 - ease(l, d - 0.5, d))); },
        phoneOn: 'home', cardPaint: (ctx) => profPaint(ctx, counts, S),
        hits: [[cardAt, 'card: profiles', 'pop', { pitch: 'E5', gain: 0.8 }], [tapAt, 'tap profile', 'click'],
          ...open.map((a, k) => [a, `app ${k + 1} opens`, 'pop', { pitch: ['C5', 'E5', 'G5'][k], gain: 0.6 }]), [open[2] + 0.1, 'banner', 'blip', { pitch: 'A5', gain: 0.5 }]],
        monitor: (ctx, l) => open.forEach((a, k) => { const kk = springU(l, a, SPRING.snappy) * (1 - ease(l, d - 0.4, d)); if (kk > 0.01) appWin(ctx, SCR.x + 22 + k * 74, SCR.y + 18 + k * 30, 260, 150, kinds[k], kk, l); }),
      };
    }
    case 'launch': {                                    // tap ▶ on a program in Apps: it opens on the PC, the banner says so
      const row = s.row ?? 1, cardAt = s.cardAt ?? 0.6, tapAt = s.tapAt ?? 1.8, ry = 200 + row * 82.2, openAt = tapAt + 0.6;
      return {
        screen: 'apps', hiAt: tapAt,
        cards: [{ at: cardAt, out: d - 1.0, still: 'apps', rect: [14, ry - 8, 564, 86], tx: 40, ty: 1080, tw: 720, press: tapAt }],
        taps: [{ at: tapAt, x: 526, y: ry + 35, send: true }],
        phone: (ctx, l) => bannerPaint(ctx, S.started(s.app), springU(l, openAt, SPRING.snappy) * (1 - ease(l, d - 0.5, d))), phoneOn: 'apps',
        hits: [[cardAt, 'card: app', 'pop', { pitch: 'E5', gain: 0.8 }], [tapAt, 'tap play', 'click'], [openAt, 'app opens', 'pop', { pitch: 'G5', gain: 0.7 }]],
        monitor: (ctx, l) => { const k = springU(l, openAt, SPRING.snappy) * (1 - ease(l, d - 0.4, d)); if (k > 0.01) appWin(ctx, SCR.x + 64, SCR.y + 26, 320, 190, s.kind || 'music', k, l); },
      };
    }
    case 'step': return { ...none, screen: s.screen };
    case 'list': return listBehaviour(s);
    case 'oldway': {
      const n = (s.steps || []).length;
      const hits = [];
      for (let i = 0; i < n; i++) hits.push([0.3 + i * stepGap(s), 'old step', 'tok', { gain: 0.6 }]);
      hits.push([strikeAt(s), 'struck out', 'thud', { pitch: 90, to: 40, gain: 0.5 }]);
      return { ...none, screen: s.screen || 'home', phoneDim: (l) => ease(l, -0.3, 0.4) * (1 - ease(l, d - 0.6, d)), hits };
    }
    case 'quiz': {                                     // choices pop in on the voice, a 3-2-1 counts down on the monitor
      const at = s.at || [0.8, 2.0, 3.2];
      return {
        ...none, screen: s.screen || 'home', phoneDim: (l) => ease(l, -0.3, 0.4) * (1 - ease(l, d - 0.6, d)),
        hits: at.map((a, k) => [a, `choice ${k + 1}`, 'pop', { pitch: ['C5', 'E5', 'G5'][k % 3], gain: 0.75 }]),
        monitor: (ctx, l) => {
          let n = null, a0 = 0; at.forEach((a, k) => { if (l >= a) { n = at.length - k; a0 = a; } });
          if (n == null || l > d) return;
          const k = springU(l, a0, SPRING.bouncy), a = 1 - ease(l, d - 0.5, d);
          withAlpha(ctx, a, () => {
            ctx.fillStyle = 'rgba(6,6,12,0.45)'; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h);
            ctx.save(); ctx.translate(SCR.x + SCR.w / 2, SCR.y + SCR.h / 2 + 40); ctx.scale(clamp(k, 0, 1.3), clamp(k, 0, 1.3));
            text(ctx, String(n), 0, 0, font(150, 900, DISPLAY), C.white, 'center'); ctx.restore();
          });
        },
      };
    }
    case 'title': {
      const b = { ...none, screen: s.screen || 'home' };
      if (s.bright || s.dark || s.asleep) {
        b.state = (l) => ({ ...(s.bright ? { violet: ease(l, -0.5, 0.6), glare: ease(l, -0.5, 0.6) * (1 - ease(l, d - 0.3, d + 1.2)) } : {}), ...(s.dark ? { violet: 1, unlit: 1 } : {}), ...(s.asleep ? { sleep: 1 } : {}) });
        if (s.bright) b.backGlow = (l) => 1.1 * ease(l, -0.5, 0.6) * (1 - ease(l, d, d + 0.5));
        return b;
      }
      if (s.heat || s.unlitUntil != null) b.state = (l) => ({
        ...(s.heat ? { heat: ease(l, -0.5, 0.8) } : {}),
        ...(s.unlitUntil != null ? { unlit: 1 - ease(l, s.unlitUntil, s.unlitUntil + 0.6) } : {}),
      });
      if (s.heat && !s.hum) b.hits = [[0.6, 'fans spin up', 'whoosh', { len: 0.9, from: 300, to: 1400, gain: 0.5 }]];
      // hum: the fans drone under a silent hook
      if (s.hum) b.hits = [[1.0, 'fan hum', 'whoosh', { len: 2.4, from: 90, to: 170, gain: 0.7 }], [3.2, 'fan hum', 'whoosh', { len: 2.4, from: 110, to: 160, gain: 0.6 }]];
      return b;
    }
    default: return { ...none };
  }
}
const stepGap = (s) => Math.min(1.0, (s.d - 3.2) / Math.max(1, (s.steps || []).length));
const strikeAt = (s) => s.d - 2.4;

// ------------------------------------------------------------------ drawing primitives
function cursor(ctx, x, y, s) {
  ctx.save(); ctx.translate(x, y); ctx.scale(2.4 * s, 2.4 * s);
  ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(0, 20); ctx.lineTo(5, 15); ctx.lineTo(9, 23); ctx.lineTo(12, 22); ctx.lineTo(8, 14); ctx.lineTo(14, 14); ctx.closePath();
  ctx.fillStyle = '#fff'; ctx.fill(); ctx.strokeStyle = '#000'; ctx.lineWidth = 1.2; ctx.stroke(); ctx.restore();
}
function padlock(ctx, x, y, s) {
  ctx.save(); ctx.translate(x, y); ctx.scale(s, s);
  ctx.strokeStyle = C.cyan; ctx.lineWidth = 5; ctx.beginPath(); ctx.arc(0, -10, 11, Math.PI, 0); ctx.lineTo(11, 0); ctx.moveTo(-11, 0); ctx.lineTo(-11, -10); ctx.stroke();
  rrect(ctx, -17, -2, 34, 26, 5); ctx.fillStyle = C.cyan; ctx.fill(); ctx.restore();
}
// a generic picture (not a user file): sky, sun, two hills
function photo(ctx, x, y, w, h) {
  ctx.save(); rrect(ctx, x, y, w, h, Math.min(w, h) * 0.08); ctx.clip();
  const g = ctx.createLinearGradient(x, y, x, y + h); g.addColorStop(0, '#6A4CFF'); g.addColorStop(0.6, '#FF7AA8'); g.addColorStop(1, '#FFC58A');
  ctx.fillStyle = g; ctx.fillRect(x, y, w, h);
  ctx.fillStyle = '#FFE9B0'; ctx.beginPath(); ctx.arc(x + w * 0.68, y + h * 0.48, h * 0.16, 0, TAU); ctx.fill();
  ctx.fillStyle = '#2B1E5C'; ctx.beginPath(); ctx.moveTo(x, y + h); ctx.lineTo(x, y + h * 0.7); ctx.quadraticCurveTo(x + w * 0.3, y + h * 0.38, x + w * 0.55, y + h * 0.72); ctx.quadraticCurveTo(x + w * 0.8, y + h * 0.5, x + w, y + h * 0.66); ctx.lineTo(x + w, y + h); ctx.fill();
  ctx.fillStyle = '#170F36'; ctx.beginPath(); ctx.moveTo(x, y + h); ctx.lineTo(x, y + h * 0.86); ctx.quadraticCurveTo(x + w * 0.5, y + h * 0.66, x + w, y + h * 0.9); ctx.lineTo(x + w, y + h); ctx.fill();
  ctx.restore();
}
function tap(ctx, x, y, u, u0) {
  const k = prog(u, u0 - 0.35, u0 + 0.9);
  if (k <= 0 || k >= 1) return;
  const press = bump(u, u0, 0.35);
  ctx.save();
  ctx.fillStyle = `rgba(255,255,255,${0.35 * press + 0.12})`; ctx.beginPath(); ctx.arc(x, y, 30 - 6 * press, 0, TAU); ctx.fill();
  const r = prog(u, u0, u0 + 0.9);
  if (r > 0) { ctx.strokeStyle = `rgba(255,255,255,${0.7 * (1 - r)})`; ctx.lineWidth = 4; ctx.beginPath(); ctx.arc(x, y, 30 + 60 * E.outCubic(r), 0, TAU); ctx.stroke(); }
  ctx.restore();
}
function drawFan(ctx, x, y, r, ang, color, a) {
  ctx.save(); ctx.translate(x, y);
  ctx.globalAlpha *= a;
  ctx.strokeStyle = color; ctx.lineWidth = 4; ctx.beginPath(); ctx.arc(0, 0, r, 0, TAU); ctx.stroke();
  ctx.rotate(ang); ctx.fillStyle = mix('#3a3d4a', color, 0.35);
  for (let i = 0; i < 5; i++) {
    ctx.rotate(TAU / 5); ctx.beginPath();
    ctx.ellipse(r * 0.42, r * 0.12, r * 0.46, r * 0.2, 0.6, 0, TAU); ctx.fill();
  }
  ctx.fillStyle = '#1c1e26'; ctx.beginPath(); ctx.arc(0, 0, r * 0.2, 0, TAU); ctx.fill();
  ctx.restore();
}
function netPoint(t) {
  const [a, b, c, d] = NET, mt = 1 - t;
  const f = (i) => mt ** 3 * a[i] + 3 * mt * mt * t * b[i] + 3 * mt * t * t * c[i] + t ** 3 * d[i];
  return [f(0), f(1)];
}
function moon(ctx, x, y, r, a) {
  withAlpha(ctx, a, () => {
    glow(ctx, x, y, r * 4, 'rgba(160,190,255,0.25)', 1);
    ctx.fillStyle = '#DDE6FF'; ctx.beginPath(); ctx.arc(x, y, r, 0, TAU); ctx.fill();
    ctx.globalCompositeOperation = 'destination-out';
    ctx.beginPath(); ctx.arc(x + r * 0.45, y - r * 0.3, r * 0.85, 0, TAU); ctx.fill();
  });
}

// ------------------------------------------------------------------ the film
export function reel(SPEC) {
  const S = STR[SPEC.lang] || STR.en;
  const SC = [];                                   // scene starts (beats)
  let acc = 0;
  SPEC.scenes.forEach((s) => { SC.push(acc); acc += s.d; });
  SC.push(acc);
  const END = SPEC.scenes.findIndex((s) => s.type === 'end');
  const T_END = END >= 0 ? SC[END] : acc + 100;
  const B = SPEC.scenes.map((s) => behaviour(s, S));
  const sceneAt = (u) => { for (let i = SC.length - 2; i >= 0; i--) if (u >= SC[i]) return i; return 0; };
  const each = (fn) => B.forEach((b, i) => fn(b, i, SC[i], SPEC.scenes[i]));

  // screens: a scene without its own screen keeps the one before it; acts move to a screen after a tap.
  // MOVES = [{t0, dur, from, to, kind}] in beats: push (slide), tab (cut), fade, up (sheet rises)
  const DUR = { push: 0.7, tab: 0.12, fade: 0.4, up: 0.45 };
  const FIRST = B[0].screen || 'home';
  const MOVES = [];
  {
    const ev = [];
    SPEC.scenes.forEach((s, i) => {
      const want = s.type === 'end' ? 'home' : B[i].screen;
      // after a hook screen the phone is away when scene 2 starts, so its screen is swapped while hidden
      if (i === 1 && want && B[0].hookOut != null) ev.push({ t0: SC[0] + B[0].hookOut + 0.8, to: want, kind: 'tab' });
      else if (i > 0 && want) ev.push({ t0: SC[i] - (DUR[s.enter] ?? 0.7), to: want, kind: s.enter || 'push' });
      (B[i].go || []).forEach((g) => ev.push({ t0: SC[i] + g.at, to: g.to, kind: g.kind }));
    });
    ev.sort((a, b) => a.t0 - b.t0);
    let cur = FIRST;
    ev.forEach((e) => { if (e.to !== cur) { MOVES.push({ ...e, from: cur, dur: DUR[e.kind] ?? 0.7 }); cur = e.to; } });
  }
  const screenAt = (u) => { let s = FIRST; for (const m of MOVES) if (u >= m.t0 + m.dur * 0.5) s = m.to; return s; };
  B.forEach((b, i) => (b.cards || []).forEach((c) => { if (!c.still) c.still = screenAt(SC[i] + (c.press ?? c.at) - 0.05); }));
  // a how-to opens without the phone: it comes in with the first step
  const PHONE_IN = SPEC.scenes[0].type === 'install' ? SC[1] - 0.55 : null;
  // ... unless it opens on a hook screen: in at the start, out when "Install" is said, back with the first step
  const HOOK_OUT = PHONE_IN != null && B[0].hookOut != null ? SC[0] + B[0].hookOut - 0.3 : null;
  const phoneVis = (u, lag = 0) => {
    if (PHONE_IN == null) return 1;
    const back = springU(u, PHONE_IN + lag, SPRING.gentle);
    if (HOOK_OUT == null) return back;
    return springU(u, 0.05 + lag, SPRING.gentle) * (1 - E.inCubic(prog(u, HOOK_OUT, HOOK_OUT + 0.5))) + back;
  };
  const TRAY = B.reduce((t, b, i) => (b.trayAt != null ? Math.min(t, SC[i] + b.trayAt) : t), Infinity);

  // ---------------- sounds
  const HITS = [[0, 'open: headline', 'whoosh', { len: 0.35, from: 500, to: 2600, gain: 0.7 }]];
  each((b, i, b0, s) => {
    if (i > 0 && s.type !== 'end') HITS.push([b0, `cut ${i + 1}`, 'whoosh', { len: 0.4, from: i % 2 ? 2400 : 600, to: i % 2 ? 600 : 2400, gain: 0.8 }]);
    (b.hits || []).forEach(([l, label, sfx, o]) => { if (b0 + l < acc) HITS.push([b0 + l, label, sfx, o]); });
  });
  const ED = END >= 0 ? SPEC.scenes[END].d : 9, ek = Math.min(1, ED / 9);
  const TE = { nexus: T_END - 0.3, store: T_END + 2.8 * ek, button: T_END + 3.8 * ek, foot: T_END + 4.8 * ek };
  if (END >= 0) HITS.push([T_END, 'end card', 'impact', { gain: 0.55 }], [T_END + 0.6, 'icon', 'bell', { pitch: 'D6', gain: 0.5 }],
    [TE.store, 'App Store line', 'tick'], [TE.button, 'Link in bio', 'pop', { pitch: 'A5', gain: 0.7 }]);
  HITS.sort((a, b) => a[0] - b[0]);

  // ---------------- PC state
  function pcState(u) {
    let off = 0, sleep = 0, violet = 0, unlit = 0, heat = 0, glare = 0, tint = null, tintK = 0;
    each((b, i, b0) => {
      if (!b.state) return;
      const r = b.state(u - b0);
      off = Math.max(off, r.off || 0); sleep = Math.max(sleep, r.sleep || 0); violet = Math.max(violet, r.violet || 0); unlit = Math.max(unlit, r.unlit || 0); glare = Math.max(glare, r.glare || 0);
      if (r.heat != null) heat = r.heat;                 // later scenes override (a check that shows all is well calms the PC)
      if (r.tintK > 0) { tint = r.tint; tintK = r.tintK; }
    });
    if (END >= 0) { const e = ease(u, T_END - 0.2, T_END + 0.8); sleep *= 1 - e; unlit *= 1 - e; heat *= 1 - e; }
    let accent = mix(C.cyan, C.violet, violet);
    if (tint) accent = mix(accent === C.cyan ? C.violet : accent, tint, tintK);
    return { off, sleep, violet, unlit, heat, glare, tint: tint && tintK > 0.5 ? tint : null, accent, dark: Math.max(off, sleep * 0.85) };
  }
  function fanAngle(u) {
    const speed = (x) => { const s = pcState(x); return (0.25 + 2.6 * (1 - Math.max(s.off, s.sleep * 0.9))) * (1 + 2.2 * s.heat); };
    let a = 0; const dx = 0.1;
    for (let x = 0; x < u; x += dx) a += speed(Math.min(x, u)) * Math.min(dx, u - x);
    return a * TAU * 0.5;
  }
  const night = (u) => {
    let k = 0;
    SPEC.scenes.forEach((s, i) => { if (s.mood === 'night' || SPEC.mood === 'night') k += ease(u, SC[i] - 0.5, SC[i] + 0.5, E.inOutSine) * (1 - ease(u, SC[i + 1] - 0.5, SC[i + 1] + 0.5, E.inOutSine)); });
    if (SPEC.mood === 'night') k = 1;
    return clamp(k);
  };

  // ---------------- backdrop
  function backdrop(ctx, u, st) {
    ctx.fillStyle = C.bg; ctx.fillRect(0, 0, W, M.H);
    const nk = night(u);
    glow(ctx, 260, 260, 1100, 'rgba(0,150,180,0.20)', 1 - nk * 0.6);
    glow(ctx, 900, 1500, 1000, 'rgba(110,60,220,0.10)', 1);
    if (nk > 0) { glow(ctx, 540, 300, 1200, 'rgba(40,60,160,0.22)', nk); moon(ctx, 990, 72, 26, nk); }
    each((b, i, b0) => { if (b.backGlow) { const g = b.backGlow(u - b0); if (g > 0) glow(ctx, 540, 700, 1300, 'rgba(155,92,255,0.22)', g); } });
  }

  // ---------------- PC
  function wallpaper(ctx, s, st, u) {
    ctx.fillStyle = '#121327'; ctx.fillRect(s.x, s.y, s.w, s.h);
    ctx.save(); ctx.beginPath(); ctx.rect(s.x, s.y, s.w, s.h); ctx.clip();
    ctx.lineWidth = 34; ctx.lineCap = 'butt';
    ctx.strokeStyle = rgba(C.violet, 0.55); ctx.beginPath(); ctx.arc(s.x + s.w * 0.12, s.y + s.h * 1.25, s.w * 0.62, -Math.PI * 0.62, -Math.PI * 0.1); ctx.stroke();
    ctx.strokeStyle = rgba(st.violet > 0.5 ? C.violet : '#00B8D9', 0.45); ctx.beginPath(); ctx.arc(s.x + s.w * 0.78, s.y + s.h * 1.45, s.w * 0.72, -Math.PI * 0.95, -Math.PI * 0.42); ctx.stroke();
    ctx.restore();
    ctx.fillStyle = '#0b0c16'; ctx.fillRect(s.x, s.y + s.h - 20, s.w, 20);
    [0, 1, 2, 3].forEach((i) => { ctx.fillStyle = i === 0 ? C.cyan : '#6b6f80'; ctx.fillRect(s.x + s.w / 2 - 42 + i * 26, s.y + s.h - 15, 11, 10); });
    const tk = springU(u, TRAY, SPRING.bouncy);           // Nexus PC in the tray once installed
    if (tk > 0.01) {
      const x = s.x + s.w - 44, y = s.y + s.h - 17, z = 14 * clamp(tk, 0, 1.3);
      rrect(ctx, x + 7 - z / 2, y + 7 - z / 2, z, z, 3); ctx.fillStyle = C.cyan; ctx.fill();
      if (tk > 0.6) text(ctx, 'N', x + 7, y + 11, font(11, 700, UI), '#04121A', 'center');
      glow(ctx, x + 7, y + 7, 40, rgba(C.cyan, 0.6), bump(u, TRAY + 0.2, 0.8));
    }
  }
  function drawPC(ctx, u) {
    const st = pcState(u);
    glow(ctx, 436, 410, 330, rgba(st.heat > 0.3 ? C.orange : st.accent === C.cyan ? '#7B4DFF' : st.accent, 0.55), 0.85 * (1 - st.dark * 0.8) * (1 - st.unlit * 0.85));
    ctx.fillStyle = '#2b2d38'; ctx.fillRect(100, 411, 830, 2);
    rrect(ctx, MON.x, MON.y, MON.w, MON.h, 14); ctx.fillStyle = '#15161d'; ctx.fill(); ctx.strokeStyle = '#3a3c48'; ctx.lineWidth = 3; ctx.stroke();
    ctx.fillStyle = '#20222b'; ctx.fillRect(418, 378, 36, 24); rrect(ctx, 325, 399, 222, 12, 6); ctx.fill();
    ctx.save(); ctx.beginPath(); ctx.rect(SCR.x, SCR.y, SCR.w, SCR.h); ctx.clip();
    wallpaper(ctx, SCR, st, u);
    each((b, i, b0) => { const l = u - b0; if (b.monitor && l > -1.5 && l < SPEC.scenes[i].d + 1.5) b.monitor(ctx, l, st); });
    if (st.dark > 0) { ctx.fillStyle = `rgba(4,4,8,${clamp(st.dark * 1.05)})`; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h); }
    each((b, i, b0) => {
      if (b.offAt == null) return;
      const col = bump(u, b0 + b.offAt + 0.18, 0.2);
      if (col > 0) { ctx.fillStyle = `rgba(200,240,255,${col * 0.8})`; ctx.fillRect(SCR.x, SCR.y + SCR.h / 2 - 2, SCR.w, 4); }
    });
    ctx.restore();
    rrect(ctx, CASE.x, CASE.y, CASE.w, CASE.h, 14); ctx.fillStyle = '#14151c'; ctx.fill(); ctx.strokeStyle = '#3a3c48'; ctx.lineWidth = 3; ctx.stroke();
    rrect(ctx, CASE.x + 12, CASE.y + 14, CASE.w - 24, 216, 8); ctx.fillStyle = '#0d0e14'; ctx.fill(); ctx.strokeStyle = '#2c2e3a'; ctx.lineWidth = 2; ctx.stroke();
    const lit = (1 - st.dark * 0.85) * (1 - st.unlit * 0.8);
    const acc2 = mix(st.accent === C.cyan ? C.violet : st.accent, '#3a3d4a', st.unlit);
    ctx.fillStyle = rgba(acc2, 0.4 + 0.6 * lit); ctx.fillRect(CASE.x + 18, CASE.y + 24, 6, 196);
    ctx.fillRect(CASE.x + 18, CASE.y + 148, CASE.w - 36, 5);
    ctx.fillStyle = '#1b1d26'; ctx.fillRect(CASE.x + 24, CASE.y + 155, CASE.w - 42, 46);
    const ang = fanAngle(u);
    drawFan(ctx, 798, 206, 32, ang, acc2, 0.45 + 0.55 * lit);
    drawFan(ctx, 764, 298, 18, ang * 1.3, acc2, 0.45 + 0.55 * lit);
    drawFan(ctx, 818, 298, 18, -ang * 1.3, acc2, 0.45 + 0.55 * lit);
    if (st.violet > 0) glow(ctx, 790, 240, 160, rgba(C.violet, 0.5), st.violet * lit);
    if (st.glare > 0) {                                  // lights way too bright: the whole corner floods violet and pink
      glow(ctx, 790, 260, 520, 'rgba(176,96,255,0.75)', st.glare);
      glow(ctx, 640, 430, 700, 'rgba(255,80,190,0.35)', st.glare);
      glow(ctx, 790, 240, 200, 'rgba(255,255,255,0.55)', st.glare * (0.85 + 0.15 * Math.sin(u * 4)));
    }
    if (st.tint) glow(ctx, 790, 240, 190, rgba(st.accent, 0.55), lit);
    if (st.heat > 0) {                                   // hot PC: orange glow on the case, heat shimmer lines above it
      glow(ctx, 790, 250, 210, rgba(C.orange, 0.55), st.heat * (0.8 + 0.2 * Math.sin(u * 5)));
      ctx.save(); ctx.strokeStyle = rgba(C.orange, 0.5 * st.heat); ctx.lineWidth = 3; ctx.lineCap = 'round';
      for (let k = 0; k < 3; k++) {
        const x0 = 752 + k * 40, ph = u * 3 + k * 2.1; ctx.beginPath();
        for (let y = 0; y <= 60; y += 6) ctx.lineTo(x0 + 7 * Math.sin(ph + y * 0.12), 112 - y - ((u * 26 + k * 20) % 20));
        ctx.stroke();
      }
      ctx.restore();
    }
    rrect(ctx, CASE.x + 14, CASE.y + 240, CASE.w - 28, 36, 6); ctx.fillStyle = '#101118'; ctx.fill();
    const breath = st.sleep > 0.9 ? 0.35 + 0.35 * Math.sin(u * 1.6) : 1;
    ctx.fillStyle = rgba(C.cyan, (1 - st.off) * breath); ctx.beginPath(); ctx.arc(848, 136, 6, 0, TAU); ctx.fill();
    glow(ctx, 848, 136, 22, rgba(C.cyan, 0.8), (1 - st.off) * breath);
  }

  // ---------------- phone
  function phonePose(u) {
    const e = springU(u, T_END - 0.6, SPRING.gentle);
    const inK = phoneVis(u);
    const cx = lerp(612, 948, e), top = lerp(902, 1270, e) + (1 - inK) * 1150, s = lerp(0.76, 0.56, e);
    const rot = lerp(-0.05, -0.085, e) + 0.008 * Math.sin(u * 0.35);
    const bob = 6 * Math.sin(u * 0.5);
    return { cx, cy: top + bob + (SH * s) / 2, s, rot, skew: 0.07 };
  }
  function phoneMatrix(p) {
    return new DOMMatrix().translate(p.cx, p.cy).rotate((p.rot * 180) / Math.PI).skewY(-p.skew * 57.3 * 0.25).skewX(p.skew * 57.3 * 0.3).scale(p.s).translate(-SW / 2, -SH / 2);
  }
  function drawPhone(ctx, u, IMG) {
    const p = phonePose(u), m = phoneMatrix(p);
    if (p.cy - (SH * p.s) / 2 > M.H + 40) return;
    ctx.save();
    glow(ctx, p.cx, p.cy, 520, 'rgba(0,200,255,0.10)', 1);
    ctx.setTransform(m);
    rrect(ctx, -44, -16, SW + 52, SH + 44, 92); ctx.fillStyle = '#0c0d12'; ctx.fill();
    rrect(ctx, -30, -24, SW + 60, SH + 48, 92); ctx.fillStyle = '#23252e'; ctx.fill();
    rrect(ctx, -24, -18, SW + 48, SH + 36, 86); ctx.fillStyle = '#050507'; ctx.fill();
    ctx.lineWidth = 3; ctx.strokeStyle = '#4a4d5a'; rrect(ctx, -30, -24, SW + 60, SH + 48, 92); ctx.stroke();
    ctx.save(); rrect(ctx, 0, 0, SW, SH, 70); ctx.clip();
    let mv = null; for (const x of MOVES) if (u >= x.t0) mv = x;
    if (mv && u < mv.t0 + mv.dur) {
      const pp = E.inOutCubic(prog(u, mv.t0, mv.t0 + mv.dur));
      if (mv.kind === 'push') {
        ctx.drawImage(IMG[mv.from], -pp * SW * 0.3, 0, SW, SH);
        ctx.fillStyle = `rgba(0,0,0,${pp * 0.5})`; ctx.fillRect(0, 0, SW, SH);
        ctx.drawImage(IMG[mv.to], (1 - pp) * SW, 0, SW, SH);
      } else {
        ctx.drawImage(IMG[mv.from], 0, 0, SW, SH);
        withAlpha(ctx, pp, () => ctx.drawImage(IMG[mv.to], 0, mv.kind === 'up' ? (1 - pp) * 70 : 0, SW, SH));
      }
    } else ctx.drawImage(IMG[mv ? mv.to : FIRST], 0, 0, SW, SH);
    each((b, k, b0) => {
      const l = u - b0;
      (b.taps || []).forEach((t) => tap(ctx, t.x, t.y, l, t.at));
      // phoneOn: the paint belongs to one screen (values drawn onto that screenshot), wherever it is on show
      if (b.phone && (!b.phoneOn || screenAt(u) === b.phoneOn)) b.phone(ctx, l);
    });
    let dark = 0, dim = 0;
    each((b, k, b0) => { if (b.phoneDark) dark = Math.max(dark, b.phoneDark(u - b0)); if (b.phoneDim) dim = Math.max(dim, b.phoneDim(u - b0)); });
    if (dim > 0) { ctx.fillStyle = `rgba(20,20,26,${0.72 * dim})`; ctx.fillRect(0, 0, SW, SH); }
    if (dark > 0) { ctx.fillStyle = `rgba(2,2,4,${dark})`; ctx.fillRect(0, 0, SW, SH); }
    const g = ctx.createLinearGradient(0, 0, SW, SH * 0.6); g.addColorStop(0, 'rgba(255,255,255,0.07)'); g.addColorStop(0.45, 'rgba(255,255,255,0)');
    ctx.fillStyle = g; ctx.fillRect(0, 0, SW, SH);
    ctx.restore();
    ctx.restore();
  }

  // ---------------- cards that fly out of the phone
  function drawCards(ctx, u, IMG) {
    const p = phonePose(u), m = phoneMatrix(p);
    each((b, i, b0) => (b.cards || []).forEach((c) => {
      const c0 = b0 + c.at, c1 = b0 + c.out;
      if (u < c0 - 0.05 || u > c1 + 0.6) return;
      const [sx, sy, sw, sh] = c.rect;
      const k = springU(u, c0, { stiffness: 210, damping: 17 });
      const back = E.inBack(prog(u, c1, c1 + 0.5), 1.4);
      const o = m.transformPoint(new DOMPoint(sx + sw / 2, sy + sh / 2));
      const ow = sw * p.s, th = (c.tw * sh) / sw;
      const t = clamp(k - back, -0.2, 1.2);
      const cx = lerp(o.x, c.tx + c.tw / 2, t), cy = lerp(o.y, c.ty + th / 2, t);
      const w = lerp(ow, c.tw, t), h = (w * sh) / sw;
      const rot = lerp(p.rot, -0.02, clamp(t));
      const press = c.press != null ? bump(u, b0 + c.press, 0.3) * 0.05 : 0;
      withAlpha(ctx, clamp(t * 3), () => {
        ctx.save(); ctx.translate(cx, cy); ctx.rotate(rot); ctx.scale(1 - press, 1 - press);
        ctx.shadowColor = 'rgba(0,0,0,0.6)'; ctx.shadowBlur = 50; ctx.shadowOffsetY = 18;
        rrect(ctx, -w / 2 - 10, -h / 2 - 10, w + 20, h + 20, 26); ctx.fillStyle = '#101118'; ctx.fill();
        ctx.shadowColor = 'transparent';
        ctx.save(); rrect(ctx, -w / 2, -h / 2, w, h, 18); ctx.clip();
        ctx.drawImage(IMG[c.still], sx, sy, sw, sh, -w / 2, -h / 2, w, h);
        if (c.tap) tap(ctx, -w / 2 + ((c.tap[0] - sx) / sw) * w, -h / 2 + ((c.tap[1] - sy) / sh) * h, u - b0, c.press);
        if (b.cardPaint) {                               // card drawn in still pixels: the scene's own paint and every tap inside the card
          ctx.save(); ctx.translate(-w / 2, -h / 2); ctx.scale(w / sw, h / sh); ctx.translate(-sx, -sy);
          b.cardPaint(ctx, u - b0);
          (b.taps || []).forEach((q) => { if (q.x >= sx && q.x <= sx + sw && q.y >= sy && q.y <= sy + sh) tap(ctx, q.x, q.y, u - b0, q.at); });
          ctx.restore();
        }
        ctx.restore();
        const g = ctx.createLinearGradient(-w / 2, 0, w / 2, 0); g.addColorStop(0, rgba(C.violet, 0.9)); g.addColorStop(1, rgba(C.cyan, 0.9));
        ctx.strokeStyle = g; ctx.lineWidth = 3; rrect(ctx, -w / 2 - 10, -h / 2 - 10, w + 20, h + 20, 26); ctx.stroke();
        ctx.restore();
      });
    }));
  }

  // ---------------- network between phone and PC
  const PULSES = [];
  each((b, i, b0) => { (b.taps || []).forEach((t) => { if (t.send !== false) PULSES.push(b0 + t.at); }); (b.pulses || []).forEach((l) => PULSES.push(b0 + l)); });
  function drawNet(ctx, u) {
    const p = phonePose(u);
    const na = clamp(phoneVis(u, 0.3));
    if (na <= 0.01) return;
    const end = [lerp(812, p.cx + 120, ease(u, T_END, T_END + 2)), lerp(918, p.cy - (SH * p.s) / 2 + 10, ease(u, T_END, T_END + 2))];
    ctx.save(); ctx.globalAlpha = na;
    ctx.setLineDash([10, 12]); ctx.lineDashOffset = -u * 9;
    ctx.strokeStyle = rgba(C.cyan, 0.55); ctx.lineWidth = 3;
    ctx.beginPath(); ctx.moveTo(...NET[0]); ctx.bezierCurveTo(...NET[1], ...NET[2], ...end); ctx.stroke();
    ctx.restore();
    PULSES.forEach((b) => {
      const k = prog(u, b, b + 0.9);
      if (k <= 0 || k >= 1) return;
      const [x, y] = netPoint(1 - E.inOutSine(k));
      glow(ctx, x, y, 34, rgba(C.cyan, 0.9), 1 - k * 0.5);
      ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(x, y, 5, 0, TAU); ctx.fill();
    });
  }

  // ---------------- type: label, headline (or old-way steps), fact
  function headSize(ctx, sc) {
    const lines = [sc.l1, sc.l2].filter(Boolean);
    return Math.min(...lines.map((l) => M.fitSize(ctx, l, 900, DISPLAY, W - 2 * X0, sc.type === 'title' ? 150 : 132, -0.02)));
  }
  function drawCopy(ctx, u, IMG) {
    SPEC.scenes.forEach((s, i) => {
      if (s.type === 'end' || u < SC[i] - 0.7 || u >= SC[i + 1]) return;
      drawSceneCopy(ctx, u, i);
      if (s.type === 'install') drawInstall(ctx, u, i, IMG);
    });
  }
  // "1 · Install Nexus PC on your PC and iPhone": the icon downloads (ring), pops, then a pulse goes to the PC
  function drawInstall(ctx, u, i, IMG) {
    const b0 = SC[i], b1 = SC[i + 1], ia = B[i].install;
    const k = springU(u, b0 + ia.showAt, SPRING.snappy);
    if (k <= 0.01) return;
    const out = E.inCubic(prog(u, b1 - 0.75, b1 - 0.3));
    const s = 250, x = X0, y = 930 + (1 - k) * 60 + out * 40;
    withAlpha(ctx, clamp(k * 1.5) * (1 - out), () => {
      const pop = springU(u, b0 + ia.popAt, SPRING.bouncy), ring = E.inOutCubic(prog(u, b0 + ia.ringAt, b0 + ia.popAt - 0.1));
      const z = 0.92 + 0.08 * pop;
      ctx.save(); ctx.translate(x + s / 2, y + s / 2); ctx.scale(z, z);
      glow(ctx, 0, 0, 240, 'rgba(0,160,255,0.35)', clamp(pop));
      ctx.save(); rrect(ctx, -s / 2, -s / 2, s, s, s * 0.23); ctx.clip();
      ctx.globalAlpha *= 0.35 + 0.65 * clamp(pop);
      ctx.drawImage(IMG.icon, 90, 90, 844, 844, -s / 2, -s / 2, s, s); ctx.restore();
      const ra = 1 - clamp(pop * 2);
      if (ra > 0) withAlpha(ctx, ra, () => {
        ctx.fillStyle = 'rgba(4,6,12,0.7)'; ctx.beginPath(); ctx.arc(0, 0, 52, 0, TAU); ctx.fill();
        ctx.lineWidth = 8; ctx.strokeStyle = '#2a2c36'; ctx.beginPath(); ctx.arc(0, 0, 38, 0, TAU); ctx.stroke();
        ctx.strokeStyle = C.cyan; ctx.lineCap = 'round'; ctx.beginPath(); ctx.arc(0, 0, 38, -Math.PI / 2, -Math.PI / 2 + TAU * Math.max(0.02, ring)); ctx.stroke();
      });
      ctx.restore();
      const tx = X0, maxw = W - 2 * X0, ty = y + s + 120;
      ctx.fillStyle = C.cyan; ctx.beginPath(); ctx.arc(tx + 38, ty - 27, 38, 0, TAU); ctx.fill();
      text(ctx, '1', tx + 38, ty - 4, font(54, 900, DISPLAY), '#04121A', 'center');
      const f1 = font(M.fitSize(ctx, S.install1, 700, UI, maxw - 100, 80), 700, UI);
      text(ctx, S.install1, tx + 100, ty, f1, C.white);
      const f2 = font(M.fitSize(ctx, S.install2, 600, UI, maxw - 100, 58), 600, UI);
      text(ctx, S.install2, tx + 100, ty + 76, f2, '#9A9DAA');
    });
  }
  function drawLabel(ctx, sc, y, red) {
    let x = X0;
    if (sc.n) {
      text(ctx, sc.n, x, y, font(48, 700, UI), red ? C.red : C.cyan);
      x += layout(ctx, sc.n, font(48, 700, UI)).width + 18;
      if (sc.tag || sc.pro) { text(ctx, '—', x, y - 4, font(34, 600, UI), red ? C.red : C.cyan); x += 54; }
    } else { ctx.fillStyle = red ? C.red : C.cyan; ctx.fillRect(x, y - 22, 34, 6); x += 52; }
    if (sc.tag) {
      text(ctx, sc.tag, x, y - 4, font(30, 700, UI), red ? C.red : '#9A9DAA', 'left', 4);
      x += layout(ctx, sc.tag, font(30, 700, UI), 4).width + sc.tag.length * 4 + 18;
    }
    if (sc.pro) {
      rrect(ctx, x, y - 34, 84, 38, 19); ctx.strokeStyle = C.violet; ctx.lineWidth = 3; ctx.stroke();
      text(ctx, 'PRO', x + 42, y - 6, font(22, 700, UI), C.violet, 'center', 2);
    }
  }
  function drawSceneCopy(ctx, u, i) {
    const sc = SPEC.scenes[i], b0 = SC[i], b1 = SC[i + 1], b = B[i];
    const lead = i === 0 ? 0.7 : 0.25;
    const out = E.inCubic(prog(u, b1 - 0.75, b1 - 0.38));
    const lk = springU(u, b0 - lead, SPRING.snappy);
    if (sc.n || sc.tag || sc.pro) withAlpha(ctx, clamp(lk) * (1 - out), () => drawLabel(ctx, sc, 492 - (1 - lk) * 30 - out * 40, sc.type === 'oldway'));
    if (sc.type === 'oldway') return drawSteps(ctx, u, i);
    if (sc.type === 'quiz') return drawQuiz(ctx, u, i);
    if (sc.bubble) return drawBubble(ctx, u, i);
    const size = headSize(ctx, sc), f = font(size, 900, DISPLAY), track = -0.02 * size;
    [sc.l1, sc.l2].filter(Boolean).forEach((line, li) => {
      const L = layout(ctx, line, f, track);
      const base = 612 + li * size * 0.98;
      L.glyphs.forEach((g, j) => {
        const k = springU(u, b0 - lead + li * 0.12 + j * 0.012, SPRING.bouncy);
        if (k <= 0) return;
        const ex = E.inBack(prog(u, b1 - 0.78 + j * 0.005 + li * 0.03, b1 - 0.4 + j * 0.005 + li * 0.03), 1.3);
        ctx.save(); ctx.beginPath(); ctx.rect(0, base - size * 1.05, W, size * 1.32); ctx.clip();
        glyph(ctx, g.ch, X0 + g.cx, base + (1 - k) * size * 0.9 - ex * size * 1.2, f, li === 1 && sc.hi2 ? C.cyan : C.white, 1, 1);
        ctx.restore();
      });
    });
    if (!sc.fact) return;
    const fk = ease(u, b0 + 0.4, b0 + 1.1);
    withAlpha(ctx, fk * (1 - out), () => {
      const y = 612 + size * 0.98 * ([sc.l1, sc.l2].filter(Boolean).length - 1) + 92;
      const ff = font(M.fitSize(ctx, sc.fact, 600, UI, W - 2 * X0, 44), 600, UI);
      ctx.save(); ctx.beginPath(); ctx.rect(X0 - 20, y - 56, W, 80); ctx.clip();
      const fy = y + (1 - fk) * 40;
      const hiAt = b0 + (b.hiAt ?? 1.0);
      if (sc.factHi && sc.fact.includes(sc.factHi)) {
        const hx = X0 + layout(ctx, sc.fact.slice(0, sc.fact.indexOf(sc.factHi)), ff).width;
        const hw = layout(ctx, sc.factHi, ff).width, hk = springU(u, hiAt, SPRING.snappy);
        if (hk > 0) { const fs = parseInt(ff.split(' ')[1]); rrect(ctx, hx - 12, fy - fs * 0.85, (hw + 24) * clamp(hk), fs * 1.15, fs * 0.3); ctx.fillStyle = rgba(C.cyan, 0.22); ctx.fill(); ctx.strokeStyle = C.cyan; ctx.lineWidth = 2; ctx.stroke(); }
      }
      text(ctx, sc.fact, X0, fy, ff, b.factViolet != null && u > b0 + b.factViolet ? C.violet : C.cyan);
      ctx.restore();
    });
  }
  // the old way: numbered steps tick in, then a red line strikes each one out
  function drawSteps(ctx, u, i) {
    const sc = SPEC.scenes[i], b0 = SC[i], b1 = SC[i + 1];
    const steps = sc.steps || [], gap = stepGap(sc), st = b0 + strikeAt(sc);
    const out = E.inCubic(prog(u, b1 - 0.75, b1 - 0.38));
    const sz = Math.min(...steps.map((s) => M.fitSize(ctx, `${steps.length}. ${s}`, 700, UI, W - 2 * X0 - 20, 58)));
    const f = font(sz, 700, UI), lh = sz * 1.32;
    steps.forEach((s, j) => {
      const k = springU(u, b0 + 0.3 + j * gap, SPRING.snappy);
      if (k <= 0.01) return;
      const y = 600 + j * lh;
      withAlpha(ctx, clamp(k) * (1 - out), () => {
        const x = X0 + (1 - k) * 60 - out * 80;
        text(ctx, `${j + 1}. ${s}`, x, y, f, '#C9CCD8');
        const w = layout(ctx, `${j + 1}. ${s}`, f).width;
        const sk = E.inOutCubic(prog(u, st + j * 0.12, st + j * 0.12 + 0.35));
        if (sk > 0) { ctx.strokeStyle = C.red; ctx.lineWidth = Math.max(5, sz * 0.09); ctx.lineCap = 'round'; ctx.beginPath(); ctx.moveTo(x - 8, y - sz * 0.33); ctx.lineTo(x - 8 + (w + 16) * sk, y - sz * 0.33); ctx.stroke(); }
      });
    });
    if (sc.fact) {
      const fk = ease(u, st + 0.3, st + 0.9);
      withAlpha(ctx, fk * (1 - out), () => text(ctx, sc.fact, X0, 600 + steps.length * lh + 30 + (1 - fk) * 30, font(M.fitSize(ctx, sc.fact, 600, UI, W - 2 * X0, 48), 600, UI), C.red));
    }
  }

  // the quiz: the question on top, then big choice pills in a column, each on its word
  function drawQuiz(ctx, u, i) {
    const sc = SPEC.scenes[i], b0 = SC[i], b1 = SC[i + 1], at = sc.at || [0.8, 2.0, 3.2];
    const out = E.inCubic(prog(u, b1 - 0.75, b1 - 0.38));
    if (sc.l1) {
      const qk = springU(u, b0 - 0.25, SPRING.snappy);
      withAlpha(ctx, clamp(qk) * (1 - out), () => text(ctx, sc.l1, X0, 600, font(M.fitSize(ctx, sc.l1, 900, DISPLAY, W - 2 * X0, 96), 900, DISPLAY), C.white));
    }
    (sc.choices || []).forEach((c, k) => {
      const pk = springU(u, b0 + at[k], SPRING.bouncy);
      if (pk <= 0.01) return;
      const sz = M.fitSize(ctx, c, 900, DISPLAY, W - 2 * X0 - 100, 104);      // long choices: the pill grows, the type shrinks to fit
      ctx.font = font(sz, 900, DISPLAY);
      const y = 680 + k * 178, w = Math.max(300, ctx.measureText(c).width + 100), h = 140;
      withAlpha(ctx, clamp(pk * 2) * (1 - out), () => {
        ctx.save(); ctx.translate(X0 + w / 2 - out * 80, y + h / 2); ctx.scale(clamp(pk, 0, 1.2), clamp(pk, 0, 1.2));
        rrect(ctx, -w / 2, -h / 2, w, h, 36); ctx.fillStyle = '#161824'; ctx.fill();
        ctx.strokeStyle = [C.cyan, C.violet, C.orange][k % 3]; ctx.lineWidth = 5; ctx.stroke();
        text(ctx, c, 0, sz * 0.365, font(sz, 900, DISPLAY), C.white, 'center');
        ctx.restore();
      });
    });
  }

  // a comment bubble (question from the comments) or a shout from another room, instead of a headline
  function drawBubble(ctx, u, i) {
    const sc = SPEC.scenes[i], b0 = SC[i], b1 = SC[i + 1], shout = sc.bubble === 'shout';
    const k = springU(u, b0 + 0.1, SPRING.bouncy), out = E.inCubic(prog(u, b1 - 0.75, b1 - 0.38));
    if (k <= 0.01) return;
    const lines = [sc.l1, sc.l2].filter(Boolean), maxw = W - 2 * X0 - 90;
    const sz = Math.min(...lines.map((l) => M.fitSize(ctx, l, 900, DISPLAY, maxw, 104))), f = font(sz, 900, DISPLAY);
    const w = Math.min(W - 2 * X0, Math.max(...lines.map((l) => layout(ctx, l, f).width)) + 90), h = 96 + lines.length * sz * 1.02 + 24;
    const x = X0, y = 440, shake = shout ? 9 * Math.sin(u * 41) * (1 - ease(u, b0 + 0.3, b0 + 1.6)) : 0;
    withAlpha(ctx, clamp(k * 2) * (1 - out), () => {
      ctx.save(); ctx.translate(x + 60 + shake - out * 60, y + h); ctx.scale(clamp(k, 0, 1.12), clamp(k, 0, 1.12)); ctx.rotate((1 - clamp(k)) * -0.08); ctx.translate(-60, -h);
      ctx.save(); ctx.shadowColor = 'rgba(0,0,0,0.5)'; ctx.shadowBlur = 40;
      ctx.fillStyle = shout ? C.red : '#F2F3F7'; rrect(ctx, 0, 0, w, h, 44); ctx.fill();
      ctx.beginPath(); ctx.moveTo(56, h - 6); ctx.lineTo(42, h + 46); ctx.lineTo(112, h - 6); ctx.fill(); ctx.restore();
      text(ctx, shout ? S.shout : S.comment, 44, 62, font(32, 700, UI), shout ? 'rgba(255,255,255,0.85)' : '#6b6f80', 'left', 1);
      lines.forEach((ln, li) => text(ctx, ln, 44, 96 + sz * 0.82 + li * sz * 1.02, f, shout ? C.white : '#0B0C12'));
      ctx.restore();
    });
  }

  // ---------------- end card
  function drawEnd(ctx, u, IMG) {
    if (END < 0 || u < T_END - 0.7) return;
    const ik = springU(u, T_END - 0.2, SPRING.bouncy);
    if (ik > 0) {
      const s = 228, x = X0, y = 690;
      ctx.save(); ctx.translate(x + s / 2, y + s / 2 + (1 - ik) * 80); ctx.scale(ik, ik); ctx.rotate((1 - ik) * -0.2);
      glow(ctx, 0, 0, 260, 'rgba(0,160,255,0.35)', clamp(ik));
      ctx.save(); rrect(ctx, -s / 2, -s / 2, s, s, s * 0.23); ctx.clip();
      ctx.drawImage(IMG.icon, 90, 90, 844, 844, -s / 2, -s / 2, s, s); ctx.restore();
      ctx.restore();
    }
    const f = font(178, 900, DISPLAY);
    const L = layout(ctx, 'Nexus PC', f, -4);
    L.glyphs.forEach((g, j) => {
      const k = springU(u, TE.nexus + 0.1 + j * 0.03, SPRING.bouncy);
      if (k <= 0) return;
      ctx.save(); ctx.beginPath(); ctx.rect(0, 960, W, 200); ctx.clip();
      glyph(ctx, g.ch, X0 + g.cx, 1110 + (1 - k) * 170, f, j >= 6 ? C.cyan : C.white);
      ctx.restore();
    });
    const sk = ease(u, TE.store, TE.store + 0.6);
    withAlpha(ctx, sk, () => text(ctx, S.store, X0, 1190 + (1 - sk) * 30, font(50, 700, UI), C.white));
    const bk = springU(u, TE.button, SPRING.bouncy);
    if (bk > 0) withAlpha(ctx, clamp(bk * 2), () => {
      const bf = font(46, 700, UI), bw = Math.max(500, layout(ctx, S.bio, bf).width + 120), bh = 92, x = X0, y = 1240;
      ctx.save(); ctx.translate(x, y + bh / 2); ctx.scale(clamp(bk, 0, 1.2), clamp(bk, 0, 1.2));
      glow(ctx, bw / 2, 0, 260, rgba(C.cyan, 0.35), 1);
      rrect(ctx, 0, -bh / 2, bw, bh, bh / 2); ctx.fillStyle = C.cyan; ctx.fill();
      text(ctx, S.bio, bw / 2, 17, bf, '#04121A', 'center');
      ctx.restore();
    });
    const fk = ease(u, TE.foot, TE.foot + 0.8);
    withAlpha(ctx, fk, () => {
      text(ctx, S.foot1, X0, 1420 + (1 - fk) * 20, font(38, 600, UI), '#9A9DAA');
      text(ctx, S.foot2, X0, 1472 + (1 - fk) * 20, font(38, 600, UI), '#9A9DAA');
    });
  }

  const A = SPEC.assets || '../../engine/assets';
  const shots = ['home', 'control', 'pc', 'monitor', 'touchpad', 'keyboard', 'files', 'rgb', 'auto', 'autos', 'autos_menu', 'auto_night', 'home_shut', 'home_sleep', 'apps'];
  const dir = SPEC.lang === 'ru' ? 'screens/ru' : 'screens';
  M.film({
    fonts: [font(100, 900, DISPLAY), font(40, 600, UI), font(40, 700, UI)],
    images: { ...Object.fromEntries(shots.map((k) => [k, `${A}/${dir}/${k}.png`])), icon: `${A}/icon.png` },
    hits: HITS,
    draw(ctx, u, t, IMG) {
      const st = pcState(u);
      backdrop(ctx, u, st);
      each((b, i, b0) => { if (b.under) b.under(ctx, u - b0); });
      drawPC(ctx, u);
      drawNet(ctx, u);
      drawPhone(ctx, u, IMG);
      drawCopy(ctx, u, IMG);
      drawCards(ctx, u, IMG);
      each((b, i, b0) => { if (b.world) b.world(ctx, u - b0); });
      drawEnd(ctx, u, IMG);
    },
  });
}
