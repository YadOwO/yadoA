// 把 App 记下的事件（Unix 秒）换成录屏里的时间（视频内秒数）。
//
// 录屏模式下 App 启动后会全屏闪一下纯品红 #FF00FF（约 0.2 秒），同时在事件日志里记一条 sync。
// 这里在录屏里找到第一帧品红，两边一对就得到偏移，其余事件都按这个偏移换算。
//
// 用法：node tools/sync.mjs [raw 目录] [--force] [--nudge-ms=0]
//   raw 目录默认 docs/promo/raw，里面是 <lang>/<scene>.mp4 和同名 .events.jsonl；
//   输出同名 .timeline.json。没有 mp4 的场景跳过；有 mp4 但没有日志的只记录时长。
//   已经对齐过、录屏和日志都没改过的跳过；--force 全部重算。
//   --nudge-ms 给所有事件整体加一个偏移（毫秒，正数往后挪），对不准时微调用（会重算）。
import fs from 'node:fs';
import path from 'node:path';
import {spawn, spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const BIN = path.join(ROOT, 'node_modules', '@remotion', 'compositor-darwin-arm64');
const FFMPEG = path.join(BIN, 'ffmpeg');
const FFPROBE = path.join(BIN, 'ffprobe');

const args = process.argv.slice(2);
const rawDir = path.resolve(args.find((a) => !a.startsWith('--')) ?? path.join(ROOT, 'raw'));
const nudge = Number((args.find((a) => a.startsWith('--nudge-ms=')) ?? '--nudge-ms=0').split('=')[1]) / 1000;

/** 检测用的采样率：录屏按这个帧率重采样，找到的闪屏时间误差不超过 1/RATE 秒。 */
const RATE = 120;
/** 缩成这么小的图再判断颜色，够用而且快。 */
const W = 12, H = 26;
/** 一帧里有这么多比例的像素是品红，就算闪屏（状态栏的字会盖住一小块）。 */
const MAGENTA_RATIO = 0.75;
/** 同一时刻既有 Core Haptics 编排又有 AppHaptics 时，在这个窗口内只保留编排（模拟器上编排会退回 AppHaptics）。 */
const DEDUPE_WINDOW = 0.03;

function probe(file) {
  const r = spawnSync(FFPROBE, ['-v', 'error', '-select_streams', 'v:0', '-show_entries',
    'stream=width,height,duration:format=duration', '-of', 'json', file], {cwd: BIN, encoding: 'utf8'});
  if (r.status !== 0) throw new Error(`ffprobe 失败：${file}\n${r.stderr}`);
  const j = JSON.parse(r.stdout);
  const s = j.streams?.[0] ?? {};
  return {width: s.width, height: s.height, duration: Number(s.duration ?? j.format?.duration ?? 0)};
}

/** 在录屏里找第一帧品红，返回视频内秒数；找不到返回 null。 */
function findFlash(file) {
  return new Promise((resolve, reject) => {
    const ff = spawn(FFMPEG, ['-v', 'error', '-i', file, '-an', '-vf', `scale=${W}:${H}:flags=area,format=rgb24`,
      // Remotion 带的 ffmpeg 没有 rawvideo 封装，用 image2pipe 装 rawvideo 编码，效果一样是一帧接一帧的 RGB
      '-r', String(RATE), '-fps_mode', 'cfr', '-c:v', 'rawvideo', '-f', 'image2pipe', 'pipe:1'], {cwd: BIN});
    const frameSize = W * H * 3;
    let pending = Buffer.alloc(0);
    let index = 0;
    let done = false;
    let stderr = '';
    ff.stderr.on('data', (d) => { stderr += d; });
    ff.stdout.on('data', (chunk) => {
      if (done) return;
      pending = Buffer.concat([pending, chunk]);
      while (pending.length >= frameSize) {
        const frame = pending.subarray(0, frameSize);
        pending = pending.subarray(frameSize);
        let hits = 0;
        for (let p = 0; p < frameSize; p += 3) {
          const r = frame[p], g = frame[p + 1], b = frame[p + 2];
          if (r > 200 && g < 80 && b > 200) hits++;
        }
        if (hits / (W * H) >= MAGENTA_RATIO) {
          done = true;
          ff.kill('SIGKILL');
          resolve(index / RATE);
          return;
        }
        index++;
      }
    });
    ff.on('close', (code) => {
      if (done) return;
      if (code !== 0 && code !== null) reject(new Error(`ffmpeg 失败：${file}\n${stderr}`));
      else resolve(null);
    });
  });
}

function readEvents(file) {
  if (!fs.existsSync(file)) return null;
  return fs.readFileSync(file, 'utf8').split('\n').filter((l) => l.trim()).map((l, i) => {
    try { return JSON.parse(l); } catch { throw new Error(`${file} 第 ${i + 1} 行不是 JSON：${l}`); }
  });
}

/** Core Haptics 编排附近 30ms 内的 AppHaptics 丢掉（那是模拟器上的退回）。 */
function dedupe(events) {
  const cores = events.filter((e) => e.type === 'core').map((e) => e.time);
  return events.filter((e) => e.type !== 'haptic' || !cores.some((t) => Math.abs(t - e.time) <= DEDUPE_WINDOW));
}

const force = args.includes('--force') || nudge !== 0;
const mtime = (f) => (fs.existsSync(f) ? fs.statSync(f).mtimeMs : 0);

async function syncOne(lang, scene, mp4) {
  const base = mp4.slice(0, -4);
  // 渲染前会自动跑一遍；录屏和日志都没变过就不重算（带 --force 或 --nudge-ms 时总是重算）
  const out0 = `${base}.timeline.json`;
  if (!force && mtime(out0) > Math.max(mtime(mp4), mtime(`${base}.events.jsonl`))) {
    console.log(`${lang}/${scene}: 已对齐，跳过`);
    return;
  }
  const info = probe(mp4);
  const raw = readEvents(`${base}.events.jsonl`);
  const out = {lang, scene, video: path.basename(mp4), width: info.width, height: info.height, duration: info.duration,
    syncVideo: null, offset: null, meta: null, events: []};
  if (raw) {
    out.meta = raw.find((e) => e.type === 'meta') ?? null;
    const sync = raw.find((e) => e.type === 'sync');
    const flash = await findFlash(mp4);
    if (!sync) console.warn(`  ! ${lang}/${scene}：日志里没有 sync`);
    if (flash === null) console.warn(`  ! ${lang}/${scene}：录屏里没找到品红闪屏`);
    if (sync && flash !== null) {
      out.syncVideo = flash;
      out.offset = sync.t - flash;
      // time 是视频内秒数；at 是闪屏之后第几秒（时间线里的入点 in 用的就是这个）
      const events = raw.filter((e) => e.type !== 'meta' && e.type !== 'sync').map(({t, ...rest}) => ({
        time: +(t - out.offset + nudge).toFixed(4), at: +(t - sync.t + nudge).toFixed(4), ...rest,
      }));
      out.events = dedupe(events).sort((a, b) => a.time - b.time);
    }
  }
  fs.writeFileSync(`${base}.timeline.json`, JSON.stringify(out, null, 1));
  const kinds = out.events.reduce((m, e) => ({...m, [e.type]: (m[e.type] ?? 0) + 1}), {});
  console.log(`${lang}/${scene}: ${info.duration.toFixed(2)}s, 闪屏 ${out.syncVideo?.toFixed(3) ?? '—'}s, 事件 ${JSON.stringify(kinds)}`);
}

if (!fs.existsSync(rawDir)) {
  console.log(`没有 ${rawDir}，跳过`);
  process.exit(0);
}
let count = 0;
for (const lang of fs.readdirSync(rawDir).sort()) {
  const dir = path.join(rawDir, lang);
  if (!fs.statSync(dir).isDirectory()) continue;
  for (const f of fs.readdirSync(dir).filter((f) => f.endsWith('.mp4') && !f.endsWith('.cfr.mp4')).sort()) {
    await syncOne(lang, f.slice(0, -4), path.join(dir, f));
    count++;
  }
}
if (count === 0) console.log('没有录屏，跳过');
