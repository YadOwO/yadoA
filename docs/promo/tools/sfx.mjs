// 用代码合成宣传视频里代表「震动」的音效：每种触感一个声音，克制、像纸和笔。
// 输出 public/sfx/<名字>.wav（48kHz、16 位、单声道）。改了参数重新运行 `npm run sfx` 即可，结果固定（随机数有种子）。
//
// 名字和 App 里的触感一一对应：AppHaptic 的 case 名直接用；Core Haptics 编排（签到、引导、芽豆插画）用 src/haptics.ts 里的映射。
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const OUT = path.join(ROOT, 'public', 'sfx');
const SR = 48000;

// ---------- 基础工具 ----------

/** 固定种子的随机数，同一个种子每次合成出来一样。 */
function rng(seed) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const buf = (seconds) => new Float32Array(Math.max(1, Math.round(seconds * SR)));

/** 把 src 叠加到 dst 的 at 秒处，乘以 gain。 */
function mix(dst, src, at = 0, gain = 1) {
  const o = Math.round(at * SR);
  for (let i = 0; i < src.length && o + i < dst.length; i++) {
    if (o + i >= 0) dst[o + i] += src[i] * gain;
  }
  return dst;
}

/** 白噪声。 */
function noise(seconds, seed) {
  const r = rng(seed);
  const b = buf(seconds);
  for (let i = 0; i < b.length; i++) b[i] = r() * 2 - 1;
  return b;
}

/** 正弦，频率可以随时间变化（f 为函数时按秒取值）。 */
function sine(seconds, f) {
  const b = buf(seconds);
  let phase = 0;
  for (let i = 0; i < b.length; i++) {
    const freq = typeof f === 'function' ? f(i / SR) : f;
    phase += (2 * Math.PI * freq) / SR;
    b[i] = Math.sin(phase);
  }
  return b;
}

/** 包络：attack 秒线性起，然后按 decay 秒（时间常数）指数衰减。 */
function env(b, attack, decay) {
  for (let i = 0; i < b.length; i++) {
    const t = i / SR;
    const a = attack > 0 ? Math.min(1, t / attack) : 1;
    const d = t < attack ? 1 : Math.exp(-(t - attack) / decay);
    b[i] *= a * d;
  }
  return b;
}

/** 任意形状的包络：shape(t, 总时长) 返回 0~1。 */
function shape(b, fn) {
  const total = b.length / SR;
  for (let i = 0; i < b.length; i++) b[i] *= fn(i / SR, total);
  return b;
}

/** 二阶滤波（RBJ biquad）。type: lowpass / highpass / bandpass。f0 可以是随时间变化的函数。 */
function biquad(b, type, f0, q = 0.707) {
  const out = new Float32Array(b.length);
  let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (let i = 0; i < b.length; i++) {
    const f = typeof f0 === 'function' ? f0(i / SR) : f0;
    const w = (2 * Math.PI * Math.min(f, SR * 0.45)) / SR;
    const cs = Math.cos(w), sn = Math.sin(w), alpha = sn / (2 * q);
    let b0, b1, b2;
    if (type === 'lowpass') { b0 = (1 - cs) / 2; b1 = 1 - cs; b2 = (1 - cs) / 2; }
    else if (type === 'highpass') { b0 = (1 + cs) / 2; b1 = -(1 + cs); b2 = (1 + cs) / 2; }
    else { b0 = alpha; b1 = 0; b2 = -alpha; }
    const a0 = 1 + alpha, a1 = -2 * cs, a2 = 1 - alpha;
    const x = b[i];
    const y = (b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0;
    x2 = x1; x1 = x; y2 = y1; y1 = y;
    out[i] = y;
  }
  return out;
}

/** 把峰值归一到 peak（线性幅度）。 */
function normalize(b, peak) {
  let m = 0;
  for (const v of b) m = Math.max(m, Math.abs(v));
  if (m > 0) for (let i = 0; i < b.length; i++) b[i] *= peak / m;
  return b;
}

/** 结尾 5ms 淡出，防止爆音。 */
function tail(b) {
  const n = Math.min(b.length, Math.round(0.005 * SR));
  for (let i = 0; i < n; i++) b[b.length - 1 - i] *= i / n;
  return b;
}

function writeWav(name, b) {
  const data = Buffer.alloc(b.length * 2);
  for (let i = 0; i < b.length; i++) {
    const v = Math.max(-1, Math.min(1, b[i]));
    data.writeInt16LE(Math.round(v * 32767), i * 2);
  }
  const h = Buffer.alloc(44);
  h.write('RIFF', 0); h.writeUInt32LE(36 + data.length, 4); h.write('WAVE', 8);
  h.write('fmt ', 12); h.writeUInt32LE(16, 16); h.writeUInt16LE(1, 20); h.writeUInt16LE(1, 22);
  h.writeUInt32LE(SR, 24); h.writeUInt32LE(SR * 2, 28); h.writeUInt16LE(2, 32); h.writeUInt16LE(16, 34);
  h.write('data', 36); h.writeUInt32LE(data.length, 40);
  fs.writeFileSync(path.join(OUT, `${name}.wav`), Buffer.concat([h, data]));
}

const db = (d) => Math.pow(10, d / 20);

// ---------- 积木 ----------

/** 一下点按：一小撮高频噪声加一个短促的音头。 */
function click({freq = 2400, len = 0.03, decay = 0.006, noiseAmt = 0.5, hp = 1800, seed = 1}) {
  const n = env(biquad(noise(len, seed), 'highpass', hp), 0.0005, decay * 0.6);
  const s = env(sine(len, freq), 0.0005, decay);
  return mix(mix(buf(len), n, 0, noiseAmt), s, 0, 1 - noiseAmt * 0.5);
}

/** 闷的一下：低频正弦往下滑，加一点低通噪声当「纸面」。 */
function thud({f0 = 120, f1 = 70, len = 0.16, decay = 0.05, body = 0.35, seed = 2}) {
  const s = env(sine(len, (t) => f1 + (f0 - f1) * Math.exp(-t / 0.03)), 0.002, decay);
  const n = env(biquad(noise(len, seed), 'lowpass', 900), 0.001, decay * 0.5);
  return mix(mix(buf(len), s, 0, 1), n, 0, body);
}

/** 笔划过纸：带通噪声，中心频率从低往高扫，带一点颗粒抖动。 */
function scratch({len = 0.18, from = 1400, to = 4200, q = 1.4, seed = 3, grain = 0.35}) {
  const r = rng(seed + 100);
  let g = 1;
  const n = noise(len, seed);
  for (let i = 0; i < n.length; i++) {
    if (i % 240 === 0) g = 1 - grain + r() * grain * 2;
    n[i] *= g;
  }
  const f = biquad(n, 'bandpass', (t) => from + (to - from) * (t / len), q);
  return shape(f, (t, T) => Math.min(1, t / 0.02) * Math.pow(Math.max(0, 1 - t / T), 1.3));
}

/** 铅笔沙沙：持续的带通噪声，用慢速的不规则起伏模拟笔画，可循环裁剪。 */
function pencil({len = 2.0, seed = 4}) {
  const r = rng(seed + 7);
  const n = noise(len, seed);
  let level = 0.6, target = 0.6;
  for (let i = 0; i < n.length; i++) {
    if (i % 1800 === 0) target = 0.35 + r() * 0.65; // 每 37ms 换一次笔压
    level += (target - level) * 0.002;
    n[i] *= level;
  }
  const a = biquad(n, 'bandpass', 3600, 0.9);
  const b2 = biquad(n, 'bandpass', 6800, 1.2);
  const out = mix(mix(buf(len), a, 0, 1), b2, 0, 0.4);
  return shape(out, (t, T) => Math.min(1, t / 0.03) * Math.min(1, (T - t) / 0.03));
}

/** 撕纸：一串密集的小噼啪，越到后面越密越响。 */
function tear({len = 0.8, seed = 5}) {
  const r = rng(seed);
  const out = buf(len);
  let t = 0;
  while (t < len) {
    const k = t / len;
    const crack = env(biquad(noise(0.012, Math.floor(r() * 1e6)), 'bandpass', 2000 + r() * 3000, 1.2), 0.0005, 0.003);
    mix(out, crack, t, (0.3 + 0.7 * k) * (0.5 + r() * 0.5));
    t += 0.004 + (1 - k) * 0.018 * r();
  }
  const bed = biquad(noise(len, seed + 9), 'bandpass', 2600, 0.7);
  mix(out, shape(bed, (tt, T) => tt / T), 0, 0.25);
  return shape(out, (tt, T) => Math.min(1, (T - tt) / 0.04));
}

/** 很轻的亮音：两个分音的短铃，用在签到抽到高档点数。 */
function chime({len = 0.5}) {
  const a = env(sine(len, 1760), 0.002, 0.16);
  const b2 = env(sine(len, 2640), 0.002, 0.09);
  return mix(mix(buf(len), a, 0, 0.7), b2, 0, 0.3);
}

// ---------- 成品 ----------

const SOUNDS = {
  // AppHaptic
  selection: () => normalize(click({freq: 3200, len: 0.02, decay: 0.004, noiseAmt: 0.6, hp: 2600, seed: 11}), db(-26)),
  tap: () => normalize(click({freq: 1300, len: 0.04, decay: 0.009, noiseAmt: 0.45, hp: 900, seed: 12}), db(-20)),
  press: () => normalize(click({freq: 900, len: 0.04, decay: 0.01, noiseAmt: 0.35, hp: 600, seed: 13}), db(-23)),
  commit: () => normalize(click({freq: 2600, len: 0.035, decay: 0.007, noiseAmt: 0.4, hp: 1800, seed: 14}), db(-18)),
  success: () => {
    const out = buf(0.16);
    mix(out, click({freq: 2200, len: 0.035, decay: 0.007, seed: 15}), 0, 0.8);
    mix(out, click({freq: 3000, len: 0.04, decay: 0.008, seed: 16}), 0.085, 1);
    return normalize(out, db(-17));
  },
  warning: () => {
    const out = buf(0.3);
    mix(out, thud({f0: 320, f1: 240, len: 0.09, decay: 0.025, body: 0.5, seed: 17}), 0);
    mix(out, thud({f0: 320, f1: 240, len: 0.09, decay: 0.025, body: 0.5, seed: 18}), 0.12);
    return normalize(out, db(-18));
  },
  error: () => {
    const out = buf(0.36);
    for (let i = 0; i < 3; i++) mix(out, thud({f0: 260, f1: 180, len: 0.09, decay: 0.022, body: 0.55, seed: 19 + i}), i * 0.09);
    return normalize(out, db(-17));
  },
  destructive: () => {
    const out = buf(0.36);
    mix(out, scratch({len: 0.2, from: 1200, to: 4600, seed: 21}), 0, 1);
    mix(out, thud({f0: 150, f1: 85, len: 0.16, decay: 0.045, seed: 22}), 0.16, 0.9);
    return normalize(out, db(-14));
  },
  restore: () => {
    const out = buf(0.2);
    mix(out, click({freq: 1500, len: 0.04, decay: 0.01, noiseAmt: 0.3, seed: 23}), 0, 0.6);
    mix(out, click({freq: 2000, len: 0.04, decay: 0.012, noiseAmt: 0.3, seed: 24}), 0.07, 1);
    return normalize(out, db(-22));
  },
  begin: () => normalize(thud({f0: 220, f1: 150, len: 0.12, decay: 0.035, body: 0.3, seed: 25}), db(-17)),
  dismiss: () => normalize(shape(biquad(noise(0.12, 26), 'lowpass', 1400), (t, T) => Math.sin(Math.PI * t / T)), db(-28)),
  landing: () => {
    const out = buf(0.5);
    mix(out, thud({f0: 110, f1: 48, len: 0.3, decay: 0.09, body: 0.45, seed: 27}), 0, 1);
    mix(out, thud({f0: 140, f1: 80, len: 0.14, decay: 0.04, body: 0.3, seed: 28}), 0.17, 0.35);
    return normalize(out, db(-11));
  },

  // Core Haptics 编排用到的零件
  'roll-tick': () => normalize(click({freq: 2800, len: 0.018, decay: 0.0035, noiseAmt: 0.55, hp: 2200, seed: 31}), db(-27)),
  'checkin-landing': () => {
    const out = buf(0.45);
    mix(out, click({freq: 2400, len: 0.03, decay: 0.006, seed: 32}), 0, 0.7);
    mix(out, thud({f0: 130, f1: 60, len: 0.26, decay: 0.07, body: 0.4, seed: 33}), 0, 1);
    return normalize(out, db(-13));
  },
  sparkle: () => normalize(chime({len: 0.5}), db(-24)),
  pen: () => normalize(pencil({len: 2.4, seed: 34}), db(-26)),
  strike: () => normalize(scratch({len: 0.22, from: 1500, to: 5000, seed: 35}), db(-17)),
  tear: () => normalize(tear({len: 0.9, seed: 36}), db(-16)),
  bean: () => {
    const out = buf(0.5);
    mix(out, click({freq: 1800, len: 0.03, decay: 0.006, seed: 37}), 0, 0.5);
    mix(out, thud({f0: 150, f1: 55, len: 0.26, decay: 0.07, body: 0.5, seed: 38}), 0, 1);
    mix(out, thud({f0: 190, f1: 110, len: 0.1, decay: 0.03, body: 0.3, seed: 39}), 0.16, 0.4);
    return normalize(out, db(-11));
  },

  // 开场：图标展开成手机屏幕时的一阵风，低处起、往上扫再落下，很轻
  whoosh: () => {
    const len = 1.1;
    const air = biquad(noise(len, 41), 'bandpass', (t) => 380 + 2200 * Math.sin(Math.PI * Math.min(1, t / (len * 0.9))) ** 2, 0.8);
    const low = biquad(noise(len, 42), 'lowpass', 320);
    const out = mix(mix(buf(len), air, 0, 1), low, 0, 0.6);
    return normalize(shape(out, (t, T) => Math.pow(Math.sin(Math.PI * Math.min(1, t / T)), 1.6) * (t < T * 0.45 ? 1 : 1 - 0.35 * (t / T - 0.45))), db(-21));
  },
};

fs.mkdirSync(OUT, {recursive: true});
for (const [name, make] of Object.entries(SOUNDS)) {
  const b = tail(make());
  writeWav(name, b);
  console.log(`public/sfx/${name}.wav  ${(b.length / SR).toFixed(2)}s`);
}
