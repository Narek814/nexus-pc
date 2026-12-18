// Nexus PC — reel 1 EN. Pure function of time: window.seek(t) paints frame t (lib/motion.js).
// Grid: fixed 120 bpm, 1 beat (u) = 0.5 s. Scenes start where the VO phrases start (audio/vo_phrases.json).
import * as M from './lib/motion.js';

const { W, H, E, prog, lerp, clamp, springU, SPRING, wobble, font, layout, glyph, text, rrect, kf, bump, mix, TAU, noise1 } = M;

const C = { bg: '#07070B', cyan: '#00DCFF', violet: '#9B5CFF', white: '#FFFFFF', grey: '#8A8D99', dim: '#2A2C36', red: '#FF4D5E', orange: '#FF9A3C' };
const DISPLAY = 'Display', UI = 'UI';

// ------------------------------------------------------------------ timeline (beats)
// scene starts: 01 power, 02 monitoring, 03 touchpad, 04 keyboard, 05 files, 06 rgb, 07 automations, end
const SC = [0, 5, 12, 15, 18, 24, 29, 37, 46];
const SCENES = [
  { n: '01', tag: 'POWER', l1: 'Shut down your PC', l2: 'from the couch', fact: 'Now · in 10 min · in 30 min', screen: 'home' },
  { n: '02', tag: 'MONITORING', l1: 'GPU temperature', l2: 'in your pocket', fact: 'GPU 45 °C · RAM 44 %', screen: 'monitor' },
  { n: '03', tag: 'TOUCHPAD', l1: 'Your phone', l2: 'is the mouse', fact: '1 finger — cursor · 2 — scroll', screen: 'touchpad' },
  { n: '04', tag: 'KEYBOARD', l1: 'And the keyboard', l2: 'too', fact: 'Type here — it lands on the PC', screen: 'keyboard' },
  { n: '05', tag: 'FILES', l1: 'Photos to your PC', l2: 'no cables', fact: '→ Downloads\\Nexus PC', screen: 'files' },
  { n: '06', tag: 'LIGHTING', pro: true, l1: 'RGB', l2: 'in one tap', fact: 'Applied to all devices', screen: 'rgb' },
  { n: '07', tag: 'AUTOMATIONS', pro: true, l1: 'Your PC runs', l2: 'on a schedule', fact: 'Every day · 23:00 · Lock PC', screen: 'auto' },
];
const sceneAt = (u) => { for (let i = SC.length - 2; i >= 0; i--) if (u >= SC[i]) return i; return 0; };

// key moments
const T = {
  cardPower: 1.2, tapPower: 3.0, off: 3.15, on: 5.0,
  cardRings: 6.0, gpuTag: 7.4,
  touch1: 13.2, touch2: 14.2,
  type0: 15.7, type1: 17.5, win: 15.25,
  cardPhotos: 18.8, tapPhotos: 20.0, fly0: 20.2, fly1: 21.6,
  cardApply: 24.6, tapApply: 25.8,
  cardSched: 29.8, clock: 31.0, phoneOff: 32.6, lock: 33.4, sleep: 35.0,
  end: 37, nexus: 36.7, store: 39.8, button: 40.8, foot: 41.8,
};

const HITS = [
  [0, 'open: headline', 'whoosh', { len: 0.35, from: 500, to: 2600, gain: 0.7 }],
  [T.cardPower, 'card: Shut Down', 'pop', { pitch: 'E5', gain: 0.8 }],
  [T.tapPower, 'tap Shut Down', 'click'],
  [T.off, 'PC powers off', 'thud', { pitch: 140, to: 50, gain: 0.8 }],
  [5, 'cut 02 + PC boots', 'whoosh', { len: 0.4, from: 2400, to: 600 }],
  [5.2, 'boot chime', 'blip', { pitch: 'A5', gain: 0.6 }],
  [T.cardRings, 'card: rings', 'pop', { pitch: 'G5', gain: 0.8 }],
  [T.gpuTag, 'GPU tag on PC', 'blip', { pitch: 'E6', gain: 0.7 }],
  [12, 'cut 03', 'whoosh', { len: 0.4, from: 600, to: 2400 }],
  [T.touch1, 'touch', 'tick'], [T.touch2, 'touch', 'tick'],
  [15, 'cut 04', 'whoosh', { len: 0.4, from: 2400, to: 600, pan: 0.2 }],
  [T.win, 'window on PC', 'pop', { pitch: 'D5', gain: 0.6 }],
  [T.type0, 'typing', 'type', { len: 0.9, gain: 0.9 }],
  [18, 'cut 05', 'whoosh', { len: 0.4, from: 600, to: 2400 }],
  [T.cardPhotos, 'card: Photos and Videos', 'pop', { pitch: 'E5', gain: 0.8 }],
  [T.tapPhotos, 'tap Photos', 'click'],
  [T.fly0 + 0.6, 'photo travels', 'whoosh', { len: 0.6, from: 900, to: 3000, gain: 0.6 }],
  [T.fly1, 'photo lands on PC', 'bell', { pitch: 'E6', gain: 0.6 }],
  [24, 'cut 06', 'whoosh', { len: 0.4, from: 2400, to: 600 }],
  [T.cardApply, 'card: Apply', 'pop', { pitch: 'G5', gain: 0.8 }],
  [T.tapApply, 'tap Apply', 'click'],
  [T.tapApply + 0.15, 'lights on', 'blip', { pitch: 'B5', gain: 0.6 }],
  [29, 'cut 07', 'whoosh', { len: 0.4, from: 600, to: 2400 }],
  [T.cardSched, 'card: schedule', 'pop', { pitch: 'E5', gain: 0.8 }],
  [T.clock, '23:00 on PC', 'tick'],
  [T.phoneOff, 'phone screen off', 'click', { gain: 0.6 }],
  [T.lock, 'PC locks', 'blip', { pitch: 'C6', gain: 0.6 }],
  [T.sleep, 'PC sleeps', 'thud', { pitch: 110, to: 45, gain: 0.5 }],
  [T.end, 'end card', 'impact', { gain: 0.55 }],
  [T.end + 0.6, 'icon', 'bell', { pitch: 'D6', gain: 0.5 }],
  [T.store, 'App Store line', 'tick'],
  [T.button, 'Link in bio', 'pop', { pitch: 'A5', gain: 0.7 }],
];

// ------------------------------------------------------------------ helpers
const ease = (u, a, b, f = E.outCubic) => f(prog(u, a, b));
function withAlpha(ctx, a, fn) { if (a <= 0.002) return; ctx.save(); ctx.globalAlpha *= clamp(a); fn(); ctx.restore(); }
function glow(ctx, x, y, r, color, a) {
  const g = ctx.createRadialGradient(x, y, 0, x, y, r);
  g.addColorStop(0, color); g.addColorStop(1, 'rgba(0,0,0,0)');
  ctx.save(); ctx.globalAlpha = a; ctx.fillStyle = g; ctx.fillRect(x - r, y - r, 2 * r, 2 * r); ctx.restore();
}
const rgba = (hex, a) => { const [r, g, b] = M.hexRgb(hex); return `rgba(${r},${g},${b},${a})`; };

// ------------------------------------------------------------------ state of the PC through the film
function pcState(u) {
  const off = ease(u, T.off, T.off + 0.5, E.inOutCubic) * (1 - ease(u, T.on, T.on + 0.7));   // 0 on -> 1 off (S1)
  const sleep = ease(u, T.sleep, T.sleep + 1.2, E.inOutCubic) * (1 - ease(u, T.end - 0.2, T.end + 0.8));
  const violet = ease(u, T.tapApply + 0.1, T.tapApply + 1.0, E.inOutCubic);
  const accent = mix(C.cyan, C.violet, violet);
  const dark = Math.max(off, sleep * 0.85);
  return { off, sleep, violet, accent, dark };
}
// fan angle: integral of speed, summed on a fixed step so it stays a pure function of u
function fanAngle(u) {
  const speed = (x) => { const s = pcState(x); return 0.25 + 2.6 * (1 - Math.max(s.off, s.sleep * 0.9)); };
  let a = 0; const dx = 0.1;
  for (let x = 0; x < u; x += dx) a += speed(Math.min(x, u)) * Math.min(dx, u - x);
  return a * TAU * 0.5;
}

// ------------------------------------------------------------------ backdrop
function backdrop(ctx, u, st) {
  ctx.fillStyle = C.bg; ctx.fillRect(0, 0, W, H);
  glow(ctx, 260, 260, 1100, 'rgba(0,150,180,0.20)', 1);
  glow(ctx, 900, 1500, 1000, 'rgba(110,60,220,0.10)', 1);
  if (st.violet > 0) glow(ctx, 540, 700, 1300, 'rgba(155,92,255,0.22)', st.violet * (1 - ease(u, SC[6] + 2, SC[6] + 6)));
}

// ------------------------------------------------------------------ the PC
const MON = { x: 195, y: 90, w: 482, h: 288 }, SCR = { x: 212, y: 107, w: 448, h: 248 };
const CASE = { x: 710, y: 125, w: 162, h: 287 };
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
function wallpaper(ctx, s, st) {
  ctx.fillStyle = '#121327'; ctx.fillRect(s.x, s.y, s.w, s.h);
  ctx.save(); ctx.beginPath(); ctx.rect(s.x, s.y, s.w, s.h); ctx.clip();
  ctx.lineWidth = 34; ctx.lineCap = 'butt';
  ctx.strokeStyle = rgba(C.violet, 0.55); ctx.beginPath(); ctx.arc(s.x + s.w * 0.12, s.y + s.h * 1.25, s.w * 0.62, -Math.PI * 0.62, -Math.PI * 0.1); ctx.stroke();
  ctx.strokeStyle = rgba(st.violet > 0.5 ? C.violet : '#00B8D9', 0.45); ctx.beginPath(); ctx.arc(s.x + s.w * 0.78, s.y + s.h * 1.45, s.w * 0.72, -Math.PI * 0.95, -Math.PI * 0.42); ctx.stroke();
  ctx.restore();
  // taskbar
  ctx.fillStyle = '#0b0c16'; ctx.fillRect(s.x, s.y + s.h - 20, s.w, 20);
  [0, 1, 2, 3].forEach((i) => { ctx.fillStyle = i === 0 ? C.cyan : '#6b6f80'; ctx.fillRect(s.x + s.w / 2 - 42 + i * 26, s.y + s.h - 15, 11, 10); });
}
function drawPC(ctx, u) {
  const st = pcState(u);
  // desk glow + line
  glow(ctx, 436, 410, 330, rgba(st.accent === C.cyan ? '#7B4DFF' : st.accent, 0.55), 0.85 * (1 - st.dark * 0.8));
  ctx.fillStyle = '#2b2d38'; ctx.fillRect(100, 411, 830, 2);
  // monitor
  rrect(ctx, MON.x, MON.y, MON.w, MON.h, 14); ctx.fillStyle = '#15161d'; ctx.fill(); ctx.strokeStyle = '#3a3c48'; ctx.lineWidth = 3; ctx.stroke();
  ctx.fillStyle = '#20222b'; ctx.fillRect(418, 378, 36, 24); rrect(ctx, 325, 399, 222, 12, 6); ctx.fill();
  ctx.save(); ctx.beginPath(); ctx.rect(SCR.x, SCR.y, SCR.w, SCR.h); ctx.clip();
  wallpaper(ctx, SCR, st);
  screenContent(ctx, u, st);
  // power off: picture collapses to a line, then black
  if (st.dark > 0) { ctx.fillStyle = `rgba(4,4,8,${clamp(st.dark * 1.05)})`; ctx.fillRect(SCR.x, SCR.y, SCR.w, SCR.h); }
  const col = bump(u, T.off + 0.18, 0.2);
  if (col > 0) { ctx.fillStyle = `rgba(200,240,255,${col * 0.8})`; ctx.fillRect(SCR.x, SCR.y + SCR.h / 2 - 2, SCR.w, 4); }
  ctx.restore();
  // case
  rrect(ctx, CASE.x, CASE.y, CASE.w, CASE.h, 14); ctx.fillStyle = '#14151c'; ctx.fill(); ctx.strokeStyle = '#3a3c48'; ctx.lineWidth = 3; ctx.stroke();
  rrect(ctx, CASE.x + 12, CASE.y + 14, CASE.w - 24, 216, 8); ctx.fillStyle = '#0d0e14'; ctx.fill(); ctx.strokeStyle = '#2c2e3a'; ctx.lineWidth = 2; ctx.stroke();
  const lit = 1 - st.dark * 0.85;
  const acc = st.accent === C.cyan ? C.violet : st.accent;           // case RGB: violet strip, brighter when violet is applied
  ctx.fillStyle = rgba(acc, 0.4 + 0.6 * lit); ctx.fillRect(CASE.x + 18, CASE.y + 24, 6, 196);
  ctx.fillRect(CASE.x + 18, CASE.y + 148, CASE.w - 36, 5);
  ctx.fillStyle = '#1b1d26'; ctx.fillRect(CASE.x + 24, CASE.y + 155, CASE.w - 42, 46);
  const ang = fanAngle(u);
  drawFan(ctx, 798, 206, 32, ang, acc, 0.45 + 0.55 * lit);
  drawFan(ctx, 764, 298, 18, ang * 1.3, acc, 0.45 + 0.55 * lit);
  drawFan(ctx, 818, 298, 18, -ang * 1.3, acc, 0.45 + 0.55 * lit);
  if (st.violet > 0) glow(ctx, 790, 240, 160, rgba(C.violet, 0.5), st.violet * lit);
  rrect(ctx, CASE.x + 14, CASE.y + 240, CASE.w - 28, 36, 6); ctx.fillStyle = '#101118'; ctx.fill();
  // power LED: steady when on, slow breathing while asleep, out when off
  const breath = st.sleep > 0.9 ? 0.35 + 0.35 * Math.sin(u * 1.6) : 1;
  ctx.fillStyle = rgba(C.cyan, (1 - st.off) * breath); ctx.beginPath(); ctx.arc(848, 136, 6, 0, TAU); ctx.fill();
  glow(ctx, 848, 136, 22, rgba(C.cyan, 0.8), (1 - st.off) * breath);
  // GPU temperature tag (S2)
  const gt = springU(u, T.gpuTag, SPRING.snappy) * (1 - ease(u, SC[2] - 0.6, SC[2]));
  if (gt > 0.01) withAlpha(ctx, clamp(gt), () => {
    const x = 888 + (1 - gt) * 30, y = 182;
    text(ctx, 'GPU', x, y, font(22, 700, UI), C.orange, 'left', 2);
    text(ctx, '45 °C', x, y + 44, font(44, 700, UI), C.orange);
    ctx.strokeStyle = rgba(C.orange, 0.7); ctx.lineWidth = 2; ctx.beginPath(); ctx.moveTo(x - 6, y + 52); ctx.lineTo(CASE.x + CASE.w - 30, 230); ctx.stroke();
  });
}

// what the monitor shows on top of the wallpaper
function screenContent(ctx, u, st) {
  const s = SCR;
  // S2: live meters on the PC screen
  const m = ease(u, SC[1] + 0.6, SC[1] + 1.6) * (1 - ease(u, SC[2] - 0.6, SC[2]));
  if (m > 0) withAlpha(ctx, m, () => {
    const vals = [[5, C.violet, 'CPU'], [0, C.cyan, 'GPU'], [44, C.red, 'RAM'], [45, C.orange, 'GPU °C']];
    vals.forEach(([v, c, l], i) => {
      const cx = s.x + 70 + i * 103, cy = s.y + 100, r = 34;
      const k = ease(u, SC[1] + 0.8 + i * 0.2, SC[1] + 2.2 + i * 0.2);
      ctx.fillStyle = 'rgba(8,8,14,0.75)'; ctx.beginPath(); ctx.arc(cx, cy, r + 14, 0, TAU); ctx.fill();
      ctx.lineWidth = 8; ctx.strokeStyle = '#2a2c36'; ctx.beginPath(); ctx.arc(cx, cy, r, 0, TAU); ctx.stroke();
      ctx.strokeStyle = c; ctx.lineCap = 'round'; ctx.beginPath(); ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + TAU * Math.max(0.02, (v / 100) * k)); ctx.stroke();
      text(ctx, i === 3 ? `${Math.round(45 * k)}°` : `${Math.round(v * k)}%`, cx, cy + 8, font(22, 700, UI), C.white, 'center');
      text(ctx, l, cx, cy + r + 34, font(15, 700, UI), '#b6b9c6', 'center', 1);
    });
  });
  // S3: cursor follows the finger on the phone
  if (u >= SC[2] - 0.2 && u < SC[3] + 0.2) {
    const [fx, fy] = finger(u);
    const cx = s.x + 60 + fx * (s.w - 120), cy = s.y + 30 + fy * (s.h - 80);
    const a = ease(u, SC[2], SC[2] + 0.5) * (1 - ease(u, SC[3] - 0.3, SC[3]));
    for (let k = 6; k >= 1; k--) {            // short trail so the motion reads at phone size
      const [tx, ty] = finger(u - k * 0.07);
      ctx.fillStyle = rgba(C.cyan, 0.22 * (1 - k / 7) * a);
      ctx.beginPath(); ctx.arc(s.x + 60 + tx * (s.w - 120), s.y + 30 + ty * (s.h - 80), 7 - k * 0.6, 0, TAU); ctx.fill();
    }
    withAlpha(ctx, a, () => cursor(ctx, cx, cy, 1 + 0.25 * bump(u, T.touch1, 0.3) + 0.25 * bump(u, T.touch2, 0.3)));
  }
  // S4: a text window types what the phone sends
  const wk = springU(u, T.win, SPRING.snappy) * (1 - ease(u, SC[4] - 0.4, SC[4]));
  if (wk > 0.01) {
    const ww = 380 * (0.7 + 0.3 * wk), wh = 130 * (0.7 + 0.3 * wk), wx = s.x + s.w / 2 - ww / 2, wy = s.y + 40;
    withAlpha(ctx, clamp(wk), () => {
      rrect(ctx, wx, wy, ww, wh, 8); ctx.fillStyle = '#E9ECF3'; ctx.fill();
      ctx.fillStyle = '#C9CEDA'; ctx.fillRect(wx, wy, ww, 22);
      ['#FF5F57', '#FEBC2E', '#28C840'].forEach((c, i) => { ctx.fillStyle = c; ctx.beginPath(); ctx.arc(wx + ww - 16 - i * 16, wy + 11, 4, 0, TAU); ctx.fill(); });
      const msg = 'Hello from my phone';
      const n = Math.floor(msg.length * prog(u, T.type0, T.type1));
      const caret = Math.floor(u * 2) % 2 === 0 || n < msg.length ? '|' : '';
      text(ctx, msg.slice(0, n) + caret, wx + 18, wy + 84, font(34 * (0.7 + 0.3 * wk), 700, UI), '#14151c');
    });
  }
  // S5: the photo lands as an open picture
  const pk = springU(u, T.fly1, SPRING.bouncy) * (1 - ease(u, SC[5] - 0.4, SC[5]));
  if (pk > 0.01) withAlpha(ctx, clamp(pk), () => {
    const pw = 200 * pk, ph = 140 * pk;
    photo(ctx, s.x + s.w / 2 - pw / 2, s.y + 40 + (1 - pk) * 40, pw, ph);
    if (pk > 0.6) text(ctx, 'Downloads\\Nexus PC', s.x + s.w / 2, s.y + 212, font(17, 700, UI), '#d8dbe6', 'center');
  });
  // S7: the clock, then the lock screen
  const ck = ease(u, T.clock, T.clock + 0.6) * (1 - ease(u, T.end - 0.4, T.end));
  if (ck > 0) withAlpha(ctx, ck, () => {
    ctx.fillStyle = `rgba(6,6,12,${0.55 + 0.35 * ease(u, T.lock, T.lock + 0.5)})`; ctx.fillRect(s.x, s.y, s.w, s.h);
    const L = ease(u, T.lock, T.lock + 0.5);
    text(ctx, '23:00', s.x + s.w / 2, s.y + 128 - L * 22, font(78, 900, DISPLAY), C.white, 'center');
    if (L > 0) withAlpha(ctx, L, () => { padlock(ctx, s.x + s.w / 2, s.y + 176, 1); text(ctx, 'Locked', s.x + s.w / 2, s.y + 226, font(16, 700, UI), '#c9ccd8', 'center', 1); });
  });
}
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

// ------------------------------------------------------------------ phone
const SW = 592, SH = 1280;   // screen still size
function phonePose(u) {
  const e = springU(u, T.end - 0.6, SPRING.gentle);
  const cx = lerp(612, 948, e), top = lerp(902, 1270, e), s = lerp(0.76, 0.56, e);
  const rot = lerp(-0.05, -0.085, e) + 0.008 * Math.sin(u * 0.35);
  const bob = 6 * Math.sin(u * 0.5);
  return { cx, cy: top + bob + (SH * s) / 2, s, rot, skew: 0.07 };
}
function phoneMatrix(p) {
  return new DOMMatrix().translate(p.cx, p.cy).rotate((p.rot * 180) / Math.PI).skewY(-p.skew * 57.3 * 0.25).skewX(p.skew * 57.3 * 0.3).scale(p.s).translate(-SW / 2, -SH / 2);
}
function screenFor(u) {
  if (u >= T.end) return 'home';
  return SCENES[sceneAt(u)].screen;
}
function drawPhone(ctx, u, IMG) {
  const p = phonePose(u), m = phoneMatrix(p);
  ctx.save();
  // contact shadow + rim glow
  glow(ctx, p.cx, p.cy, 520, 'rgba(0,200,255,0.10)', 1);
  ctx.setTransform(m);
  // depth: the phone's side, offset back-left
  rrect(ctx, -44, -16, SW + 52, SH + 44, 92); ctx.fillStyle = '#0c0d12'; ctx.fill();
  rrect(ctx, -30, -24, SW + 60, SH + 48, 92); ctx.fillStyle = '#23252e'; ctx.fill();
  rrect(ctx, -24, -18, SW + 48, SH + 36, 86); ctx.fillStyle = '#050507'; ctx.fill();
  ctx.lineWidth = 3; ctx.strokeStyle = '#4a4d5a'; rrect(ctx, -30, -24, SW + 60, SH + 48, 92); ctx.stroke();
  // screen
  ctx.save(); rrect(ctx, 0, 0, SW, SH, 70); ctx.clip();
  const cur = screenFor(u);
  // push transition: the next screen slides in during the half beat before the cut
  const nextIdx = SC.findIndex((b) => b > u);
  const nb = SC[nextIdx];
  const nextScreen = nb !== undefined ? screenFor(nb + 0.01) : cur;
  const pp = nb !== undefined ? E.inOutCubic(prog(u, nb - 0.7, nb)) : 0;
  if (pp > 0 && nextScreen !== cur) {
    ctx.drawImage(IMG[cur], -pp * SW * 0.3, 0, SW, SH);
    ctx.fillStyle = `rgba(0,0,0,${pp * 0.5})`; ctx.fillRect(0, 0, SW, SH);
    ctx.drawImage(IMG[nextScreen], (1 - pp) * SW, 0, SW, SH);
  } else ctx.drawImage(IMG[cur], 0, 0, SW, SH);
  phoneOverlays(ctx, u);
  // phone screen off (S7) — "even when your phone is off"
  const off = ease(u, T.phoneOff, T.phoneOff + 0.35, E.inCubic) * (1 - ease(u, T.end - 0.1, T.end + 0.6));
  if (off > 0) { ctx.fillStyle = `rgba(2,2,4,${off})`; ctx.fillRect(0, 0, SW, SH); }
  // glass sheen
  const g = ctx.createLinearGradient(0, 0, SW, SH * 0.6); g.addColorStop(0, 'rgba(255,255,255,0.07)'); g.addColorStop(0.45, 'rgba(255,255,255,0)');
  ctx.fillStyle = g; ctx.fillRect(0, 0, SW, SH);
  ctx.restore();
  ctx.restore();
}
// touch feedback drawn in screen space (a finger ring), plus the touchpad finger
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
function finger(u) {   // normalised touchpad position over S3
  const k = prog(u, SC[2] + 0.3, SC[3] - 0.4);
  return [0.5 + 0.32 * Math.sin(k * TAU * 0.9 + 0.4) + 0.05 * noise1(u * 2, 4), 0.45 + 0.28 * Math.sin(k * TAU * 1.4) + 0.05 * noise1(u * 2, 9)];
}
function phoneOverlays(ctx, u) {
  tap(ctx, 160, 496, u, T.tapPower);          // Shut Down
  tap(ctx, 172, 314, u, T.tapPhotos);         // Photos and Videos
  tap(ctx, 296, 694, u, T.tapApply);          // Apply
  if (u >= SC[2] && u < SC[3]) {               // touchpad finger
    const [fx, fy] = finger(u);
    const a = ease(u, SC[2] + 0.2, SC[2] + 0.6) * (1 - ease(u, SC[3] - 0.5, SC[3] - 0.1));
    const x = 40 + fx * 500, y = 120 + fy * 560;
    withAlpha(ctx, a, () => {
      ctx.fillStyle = 'rgba(255,255,255,0.28)'; ctx.beginPath(); ctx.arc(x, y, 34, 0, TAU); ctx.fill();
      ctx.strokeStyle = 'rgba(255,255,255,0.7)'; ctx.lineWidth = 3; ctx.stroke();
    });
    [T.touch1, T.touch2].forEach((b) => tap(ctx, x, y, u, b));
  }
  if (u >= SC[3] && u < SC[4]) {               // keys light up as the text types
    const keys = [[319, 900], [373, 900], [578, 900], [578, 900], [608, 900]];
    const n = Math.floor(19 * prog(u, T.type0, T.type1));
    if (n > 0 && u < T.type1) {
      const kx = 40 + ((n * 97) % 512), ky = 900 + ((n * 53) % 3) * 82;
      ctx.fillStyle = 'rgba(255,255,255,0.22)'; rrect(ctx, kx - 26, ky - 40, 52, 76, 10); ctx.fill();
    }
  }
}

// ------------------------------------------------------------------ cards that fly out of the phone
// [beat in, beat out, still, source rect, target x, target y, target width]
const CARDS = [
  [T.cardPower, SC[1] - 1.0, 'home', [30, 437, 260, 118], 48, 1040, 520],
  [T.cardRings, SC[2] - 1.0, 'monitor', [18, 228, 556, 166], 40, 1000, 760],
  [T.cardPhotos, SC[5] - 1.0, 'files', [38, 272, 524, 86], 50, 1060, 720],
  [T.cardApply, SC[6] - 1.0, 'rgb', [50, 642, 492, 104], 50, 1080, 640],
  [T.cardSched, SC[7] - 1.1, 'auto', [22, 436, 548, 258], 40, 980, 700],
];
function drawCards(ctx, u, IMG) {
  const p = phonePose(u), m = phoneMatrix(p);
  CARDS.forEach(([b0, b1, still, [sx, sy, sw, sh], tx, ty, tw]) => {
    if (u < b0 - 0.05 || u > b1 + 0.6) return;
    const k = springU(u, b0, { stiffness: 210, damping: 17 });
    const back = E.inBack(prog(u, b1, b1 + 0.5), 1.4);
    const o = m.transformPoint(new DOMPoint(sx + sw / 2, sy + sh / 2));
    const ow = sw * p.s;
    const th = (tw * sh) / sw;
    const t = clamp(k - back * 1.0, -0.2, 1.2);
    const cx = lerp(o.x, tx + tw / 2, t), cy = lerp(o.y, ty + th / 2, t);
    const w = lerp(ow, tw, t), h = (w * sh) / sw;
    const rot = lerp(p.rot, -0.02, clamp(t));
    const press = (b0 === T.cardPower ? bump(u, T.tapPower, 0.3) : b0 === T.cardPhotos ? bump(u, T.tapPhotos, 0.3) : b0 === T.cardApply ? bump(u, T.tapApply, 0.3) : 0) * 0.05;
    withAlpha(ctx, clamp(t * 3), () => {
      ctx.save(); ctx.translate(cx, cy); ctx.rotate(rot); ctx.scale(1 - press, 1 - press);
      ctx.shadowColor = 'rgba(0,0,0,0.6)'; ctx.shadowBlur = 50; ctx.shadowOffsetY = 18;
      rrect(ctx, -w / 2 - 10, -h / 2 - 10, w + 20, h + 20, 26); ctx.fillStyle = '#101118'; ctx.fill();
      ctx.shadowColor = 'transparent';
      ctx.save(); rrect(ctx, -w / 2, -h / 2, w, h, 18); ctx.clip();
      ctx.drawImage(IMG[still], sx, sy, sw, sh, -w / 2, -h / 2, w, h); ctx.restore();
      const g = ctx.createLinearGradient(-w / 2, 0, w / 2, 0); g.addColorStop(0, rgba(C.violet, 0.9)); g.addColorStop(1, rgba(C.cyan, 0.9));
      ctx.strokeStyle = g; ctx.lineWidth = 3; rrect(ctx, -w / 2 - 10, -h / 2 - 10, w + 20, h + 20, 26); ctx.stroke();
      ctx.restore();
    });
  });
  // S5: the photo travels from the phone along the network to the PC
  if (u > T.fly0 && u < T.fly1 + 0.1) {
    const k = E.inOutCubic(prog(u, T.fly0, T.fly1));
    const [x, y] = netPoint(1 - k);
    const s = lerp(1, 0.55, k), w = 170 * s, h = 120 * s;
    ctx.save(); ctx.translate(x, y); ctx.rotate(0.15 * Math.sin(k * 6));
    ctx.shadowColor = rgba(C.cyan, 0.6); ctx.shadowBlur = 30;
    photo(ctx, -w / 2, -h / 2, w, h); ctx.restore();
  }
}

// ------------------------------------------------------------------ the network between phone and PC
const NET = [[876, 392], [985, 470], [1010, 780], [812, 918]];
function netPoint(t) {
  const [a, b, c, d] = NET, mt = 1 - t;
  const f = (i) => mt ** 3 * a[i] + 3 * mt * mt * t * b[i] + 3 * mt * t * t * c[i] + t ** 3 * d[i];
  return [f(0), f(1)];
}
function drawNet(ctx, u) {
  const p = phonePose(u);
  const end = [lerp(812, p.cx + 120, ease(u, T.end, T.end + 2)), lerp(918, p.cy - (SH * p.s) / 2 + 10, ease(u, T.end, T.end + 2))];
  ctx.save();
  ctx.setLineDash([10, 12]); ctx.lineDashOffset = -u * 9;
  ctx.strokeStyle = rgba(C.cyan, 0.55); ctx.lineWidth = 3;
  ctx.beginPath(); ctx.moveTo(...NET[0]); ctx.bezierCurveTo(...NET[1], ...NET[2], ...end); ctx.stroke();
  ctx.restore();
  // command pulses phone -> PC on every tap
  [T.tapPower, T.touch1, T.touch2, T.type0, T.type0 + 0.8, T.tapApply, T.clock - 0.6].forEach((b) => {
    const k = prog(u, b, b + 0.9);
    if (k <= 0 || k >= 1) return;
    const [x, y] = netPoint(1 - E.inOutSine(k));
    glow(ctx, x, y, 34, rgba(C.cyan, 0.9), 1 - k * 0.5);
    ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(x, y, 5, 0, TAU); ctx.fill();
  });
}

// ------------------------------------------------------------------ type: label, headline, fact
const X0 = 72;
function headSize(ctx, sc) {
  const a = M.fitSize(ctx, sc.l1, 900, DISPLAY, W - 2 * X0, 132, -0.02);
  const b = M.fitSize(ctx, sc.l2, 900, DISPLAY, W - 2 * X0, 132, -0.02);
  return Math.min(a, b);
}
function drawCopy(ctx, u) {
  for (let i = 0; i < SCENES.length; i++) if (u >= SC[i] - 0.7 && u < SC[i + 1]) drawSceneCopy(ctx, u, i);
}
function drawSceneCopy(ctx, u, i) {
  const sc = SCENES[i], b0 = SC[i], b1 = SC[i + 1];
  const lead = i === 0 ? 0.7 : 0.25;                     // the copy is already in when the cut lands
  const out = E.inCubic(prog(u, b1 - 0.75, b1 - 0.38));
  // label
  const lk = springU(u, b0 - lead, SPRING.snappy);
  withAlpha(ctx, clamp(lk) * (1 - out), () => {
    const y = 492 - (1 - lk) * 30 - out * 40;
    text(ctx, sc.n, X0, y, font(48, 700, UI), C.cyan);
    const nW = layout(ctx, sc.n, font(48, 700, UI)).width;
    text(ctx, '—', X0 + nW + 18, y - 4, font(34, 600, UI), C.cyan);
    text(ctx, sc.tag, X0 + nW + 72, y - 4, font(30, 700, UI), '#9A9DAA', 'left', 4);
    if (sc.pro) {
      const tw = layout(ctx, sc.tag, font(30, 700, UI), 4).width + sc.tag.length * 4;
      const px = X0 + nW + 72 + tw + 18;
      rrect(ctx, px, y - 34, 84, 38, 19); ctx.strokeStyle = C.violet; ctx.lineWidth = 3; ctx.stroke();
      text(ctx, 'PRO', px + 42, y - 6, font(22, 700, UI), C.violet, 'center', 2);
    }
  });
  // headline, per glyph, from below with a little overshoot; exits up
  const size = headSize(ctx, sc), f = font(size, 900, DISPLAY), track = -0.02 * size;
  [sc.l1, sc.l2].forEach((line, li) => {
    const L = layout(ctx, line, f, track);
    const base = 612 + li * size * 0.98;
    L.glyphs.forEach((g, j) => {
      const k = springU(u, b0 - lead + li * 0.12 + j * 0.012, SPRING.bouncy);
      if (k <= 0) return;
      const ex = E.inBack(prog(u, b1 - 0.78 + j * 0.005 + li * 0.03, b1 - 0.4 + j * 0.005 + li * 0.03), 1.3);
      ctx.save(); ctx.beginPath(); ctx.rect(0, base - size * 1.05, W, size * 1.32); ctx.clip();
      glyph(ctx, g.ch, X0 + g.cx, base + (1 - k) * size * 0.9 - ex * size * 1.2, f, C.white, 1, 1);
      ctx.restore();
    });
  });
  // fact line
  const fk = ease(u, b0 + 0.4, b0 + 1.1);
  withAlpha(ctx, fk * (1 - out), () => {
    const y = 612 + size * 0.98 + 92;
    ctx.save(); ctx.beginPath(); ctx.rect(X0, y - 50, W, 70); ctx.clip();
    text(ctx, sc.fact, X0, y + (1 - fk) * 40, font(44, 600, UI), sc.pro && u > T.tapApply && i === 5 ? C.violet : C.cyan);
    ctx.restore();
  });
}

// ------------------------------------------------------------------ end card
function drawEnd(ctx, u, IMG) {
  if (u < T.end - 0.7) return;
  // icon
  const ik = springU(u, T.end - 0.2, SPRING.bouncy);
  if (ik > 0) {
    const s = 228, x = X0, y = 690;
    ctx.save(); ctx.translate(x + s / 2, y + s / 2 + (1 - ik) * 80); ctx.scale(ik, ik); ctx.rotate((1 - ik) * -0.2);
    glow(ctx, 0, 0, 260, 'rgba(0,160,255,0.35)', clamp(ik));
    ctx.save(); rrect(ctx, -s / 2, -s / 2, s, s, s * 0.23); ctx.clip();
    ctx.drawImage(IMG.icon, 90, 90, 844, 844, -s / 2, -s / 2, s, s); ctx.restore();
    ctx.restore();
  }
  // Nexus PC
  const f = font(178, 900, DISPLAY);
  const L = layout(ctx, 'Nexus PC', f, -4);
  L.glyphs.forEach((g, j) => {
    const k = springU(u, T.nexus + 0.1 + j * 0.03, SPRING.bouncy);
    if (k <= 0) return;
    ctx.save(); ctx.beginPath(); ctx.rect(0, 960, W, 200); ctx.clip();
    glyph(ctx, g.ch, X0 + g.cx, 1110 + (1 - k) * 170, f, j >= 6 ? C.cyan : C.white);
    ctx.restore();
  });
  const sk = ease(u, T.store, T.store + 0.6);
  withAlpha(ctx, sk, () => text(ctx, 'Download on the App Store', X0, 1190 + (1 - sk) * 30, font(50, 700, UI), C.white));
  const bk = springU(u, T.button, SPRING.bouncy);
  if (bk > 0) withAlpha(ctx, clamp(bk * 2), () => {
    const bw = 500, bh = 92, x = X0, y = 1240;
    ctx.save(); ctx.translate(x, y + bh / 2); ctx.scale(clamp(bk, 0, 1.2), clamp(bk, 0, 1.2));
    glow(ctx, bw / 2, 0, 260, rgba(C.cyan, 0.35), 1);
    rrect(ctx, 0, -bh / 2, bw, bh, bh / 2); ctx.fillStyle = C.cyan; ctx.fill();
    text(ctx, 'Link in bio', bw / 2, 17, font(46, 700, UI), '#04121A', 'center');
    ctx.restore();
  });
  const fk = ease(u, T.foot, T.foot + 0.8);
  withAlpha(ctx, fk, () => {
    text(ctx, 'For Windows PCs', X0, 1420 + (1 - fk) * 20, font(38, 600, UI), '#9A9DAA');
    text(ctx, 'Works on your home network', X0, 1472 + (1 - fk) * 20, font(38, 600, UI), '#9A9DAA');
  });
}

// ------------------------------------------------------------------ film
M.film({
  fonts: [font(100, 900, DISPLAY), font(40, 600, UI), font(40, 700, UI)],
  images: {
    home: 'assets/screens/home.png', monitor: 'assets/screens/monitor.png', touchpad: 'assets/screens/touchpad.png',
    keyboard: 'assets/screens/keyboard.png', files: 'assets/screens/files.png', rgb: 'assets/screens/rgb.png',
    auto: 'assets/screens/auto.png', icon: 'assets/icon.png',
  },
  hits: HITS,
  draw(ctx, u, t, IMG) {
    const st = pcState(u);
    backdrop(ctx, u, st);
    drawPC(ctx, u);
    drawNet(ctx, u);
    drawPhone(ctx, u, IMG);
    drawCopy(ctx, u);
    drawCards(ctx, u, IMG);
    drawEnd(ctx, u, IMG);
  },
});
