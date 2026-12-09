// 渲染前把素材放进 Remotion 能读到的 public/clips/，并写一份清单 public/clips/manifest.json。
//
// - raw/<lang>/<scene>.mp4 和对齐好的 <scene>.timeline.json（npm run sync 生成）
// - raw/stills/region-<地区>.png：各地区的记账页，不分语言，两版共用
// - raw/stills/feature-<名>-<lang>.png：功能快切的静帧，按语言分；清单里去掉语言后缀，记为 feature-<名>
// - docs/appstore/raw/<lang>/*.png：App Store 截图的原始画面，还没有录屏或静帧时当占位
// - App 图标的两层 SVG（yadoA/AppIcon.icon/Assets），标题页和结尾拼图标用
// - 系统自带的 New York 字体（只在本机渲染时用，不进 git）
//
// 每张图都记下宽高：不是 1320 × 2868 的（例如 iPhone Duo 内屏）按原比例放成圆角卡片，不套手机框。
// public/clips/ 整个是生成的，每次重建。
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const REPO = path.resolve(ROOT, '..', '..');
// PROMO_RAW 可以换一个素材目录（测试用），默认 docs/promo/raw
const RAW = path.resolve(process.env.PROMO_RAW ?? path.join(ROOT, 'raw'));
const STILLS = path.join(RAW, 'stills');
const APPSTORE_RAW = path.join(REPO, 'docs', 'appstore', 'raw');
const OUT = path.join(ROOT, 'public', 'clips');
const LANGS = ['zh', 'en'];

const BIN = path.join(ROOT, 'node_modules', '@remotion', 'compositor-darwin-arm64');

/**
 * 把模拟器录屏转成恒定 60 帧、每半秒一个关键帧的 H.264，结果缓存在 raw/<lang>/<scene>.cfr.mp4，录屏没变就不重转。
 *
 * 模拟器只在画面变化时出帧，两帧之间可能隔好几秒；Remotion 在这种变帧率文件里取帧会落到更早的画面上，
 * 和 sync.mjs 按恒定帧率算出的时间对不上。转成恒定帧率后时间轴不变（第 t 秒仍是原片第 t 秒那一帧）。
 */
function toConstantFrameRate(src) {
  const dst = src.replace(/\.mp4$/, '.cfr.mp4');
  if (fs.existsSync(dst) && fs.statSync(dst).mtimeMs >= fs.statSync(src).mtimeMs) return dst;
  const r = spawnSync(path.join(BIN, 'ffmpeg'), ['-v', 'error', '-y', '-i', src, '-an',
    '-r', '60', '-fps_mode', 'cfr', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '16', '-g', '30',
    '-pix_fmt', 'yuv420p', dst], {cwd: BIN, encoding: 'utf8'});
  if (r.status !== 0) throw new Error(`转恒定帧率失败：${src}\n${r.stderr}`);
  return dst;
}

/** 硬链接省空间，跨卷时退回复制。 */
function place(src, dst) {
  fs.mkdirSync(path.dirname(dst), {recursive: true});
  try { fs.linkSync(src, dst); } catch { fs.copyFileSync(src, dst); }
}

/** 读 PNG 头里的宽高。 */
function pngSize(file) {
  const b = Buffer.alloc(24);
  const fd = fs.openSync(file, 'r');
  fs.readSync(fd, b, 0, 24, 0);
  fs.closeSync(fd);
  return {width: b.readUInt32BE(16), height: b.readUInt32BE(20)};
}

/** 放一张图进 public/clips，返回清单里的条目。 */
function image(src, rel) {
  place(src, path.join(OUT, rel));
  return {src: `clips/${rel}`, ...pngSize(src)};
}

fs.rmSync(OUT, {recursive: true, force: true});
fs.mkdirSync(OUT, {recursive: true});

const manifest = {generatedAt: new Date().toISOString(), langs: {}, fonts: {}, brand: {}};
const stills = fs.existsSync(STILLS) ? fs.readdirSync(STILLS).filter((f) => f.endsWith('.png')).sort() : [];

for (const lang of LANGS) {
  const entry = {videos: {}, images: {}, placeholders: {}};
  const dir = path.join(RAW, lang);
  if (fs.existsSync(dir)) {
    for (const f of fs.readdirSync(dir).filter((f) => f.endsWith('.mp4') && !f.endsWith('.cfr.mp4')).sort()) {
      const scene = f.slice(0, -4);
      const timelineFile = path.join(dir, `${scene}.timeline.json`);
      const timeline = fs.existsSync(timelineFile) ? JSON.parse(fs.readFileSync(timelineFile, 'utf8')) : null;
      if (!timeline || timeline.syncVideo == null) console.warn(`! ${lang}/${scene}.mp4 没对齐上（看 npm run sync 的输出），这段没有触感和手指，入点按视频开头算`);
      place(toConstantFrameRate(path.join(dir, f)), path.join(OUT, lang, f));
      entry.videos[scene] = {
        src: `clips/${lang}/${f}`,
        duration: timeline?.duration ?? null,
        syncVideo: timeline?.syncVideo ?? 0,
        events: timeline?.events ?? [],
      };
    }
  }
  for (const f of stills) {
    const name = f.slice(0, -4);
    if (name.startsWith('feature-')) {
      const m = name.match(/^(feature-.+)-(zh|en)$/);
      if (m && m[2] === lang) entry.images[m[1]] = image(path.join(STILLS, f), `stills/${f}`);
    } else {
      entry.images[name] = image(path.join(STILLS, f), `stills/${f}`);
    }
  }
  const placeholderDir = path.join(APPSTORE_RAW, lang);
  if (fs.existsSync(placeholderDir)) {
    for (const f of fs.readdirSync(placeholderDir).filter((f) => f.endsWith('.png'))) {
      entry.placeholders[f.slice(0, -4)] = image(path.join(placeholderDir, f), `${lang}/placeholder-${f}`);
    }
  }
  manifest.langs[lang] = entry;
  console.log(`${lang}: 录屏 ${Object.keys(entry.videos).length}，静帧 ${Object.keys(entry.images).length}，占位 ${Object.keys(entry.placeholders).length}`);
}

for (const layer of ['01-body', '02-tick']) {
  const src = path.join(REPO, 'yadoA', 'AppIcon.icon', 'Assets', `${layer}.svg`);
  if (fs.existsSync(src)) {
    place(src, path.join(OUT, 'brand', `${layer}.svg`));
    manifest.brand[layer] = `clips/brand/${layer}.svg`;
  }
}

const newYork = '/System/Library/Fonts/NewYork.ttf';
if (fs.existsSync(newYork)) {
  fs.mkdirSync(path.join(OUT, 'fonts'), {recursive: true});
  fs.copyFileSync(newYork, path.join(OUT, 'fonts', 'NewYork.ttf'));
  manifest.fonts.newYork = 'clips/fonts/NewYork.ttf';
}

// 纸面颗粒：截图页用 SVG feTurbulence 实时算，视频里每帧都算太慢，这里先烘成一张可平铺的 PNG。
// 颜色和截图页一样（.45/.40/.33），透明度是噪声 × 0.10。
function grainPNG(size, seed) {
  let s = seed >>> 0;
  const rand = () => { s = (s + 0x6d2b79f5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  const fine = Float32Array.from({length: size * size}, rand);
  const coarse = Float32Array.from({length: (size / 4) * (size / 4)}, rand);
  const rows = Buffer.alloc((size * 4 + 1) * size);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      // 细颗粒为主，叠一层 4 倍大的粗颗粒，接近 fractalNoise 的层次
      const n = 0.65 * fine[y * size + x] + 0.35 * coarse[Math.floor(y / 4) * (size / 4) + Math.floor(x / 4)];
      const o = y * (size * 4 + 1) + 1 + x * 4;
      rows[o] = 115; rows[o + 1] = 102; rows[o + 2] = 84; rows[o + 3] = Math.round(255 * 0.1 * Math.min(1, n * 1.3));
    }
  }
  const crcT = new Int32Array(256).map((_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c; });
  const crc = (b) => { let c = -1; for (const v of b) c = crcT[(c ^ v) & 255] ^ (c >>> 8); return (c ^ -1) >>> 0; };
  const chunk = (t, d) => { const l = Buffer.alloc(4); l.writeUInt32BE(d.length); const td = Buffer.concat([Buffer.from(t), d]); const c = Buffer.alloc(4); c.writeUInt32BE(crc(td)); return Buffer.concat([l, td, c]); };
  const ih = Buffer.alloc(13); ih.writeUInt32BE(size, 0); ih.writeUInt32BE(size, 4); ih[8] = 8; ih[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ih), chunk('IDAT', zlib.deflateSync(rows)), chunk('IEND', Buffer.alloc(0))]);
}
fs.writeFileSync(path.join(OUT, 'grain.png'), grainPNG(320, 20261203));

fs.writeFileSync(path.join(OUT, 'manifest.json'), JSON.stringify(manifest, null, 1));
console.log('public/clips/manifest.json');
