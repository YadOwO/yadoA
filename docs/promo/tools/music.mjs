// 给成片配背景音乐：音效响时音乐自动压低约 7 dB，开头淡入、结尾淡出，整体响度拉到约 -16 LUFS（真峰值约 -1.5 dBTP）。
//
// 用法：node tools/music.mjs <成片.mp4> <音乐.mp3> <输出.mp4>
// 音乐文件放 raw/music/（不进 git：免费曲库的授权不允许单独再分发音乐文件）。
import {spawnSync} from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const BIN = path.join(ROOT, 'node_modules', '@remotion', 'compositor-darwin-arm64');
const [video, music, out] = process.argv.slice(2).map((p) => path.resolve(p));
if (!video || !music || !out) {
  console.error('用法：node tools/music.mjs <成片.mp4> <音乐.mp3> <输出.mp4>');
  process.exit(1);
}
const SR = 48000;
const env = {...process.env, DYLD_LIBRARY_PATH: BIN};
const ff = (args, opts = {}) => spawnSync(path.join(BIN, 'ffmpeg'), args, {cwd: BIN, env, maxBuffer: 1 << 30, ...opts});
const db2 = (d) => 10 ** (d / 20);

/** 解码成 48k 双声道 16 位 PCM，返回交错的 Int16Array。 */
function decode(file) {
  const b = ff(['-v', 'error', '-i', file, '-vn', '-ac', '2', '-ar', String(SR), '-f', 'wav', 'pipe:1']).stdout;
  let i = 12;
  while (i < b.length - 8) {
    const id = b.toString('ascii', i, i + 4);
    const size = b.readUInt32LE(i + 4);
    if (id === 'data') {
      // 输出到管道时 ffmpeg 不知道总长度，data 块大小写成 0xFFFFFFFF，按剩下的全部算
      const len = Math.min(size, b.length - i - 8);
      return new Int16Array(b.buffer.slice(b.byteOffset + i + 8, b.byteOffset + i + 8 + len - (len % 4)));
    }
    i += 8 + size;
  }
  throw new Error(`解码失败：${file}`);
}

/** 浮点样本乘上增益写成 16 位 WAV。 */
function writeWav(file, samples, gain) {
  const pcm = Buffer.alloc(samples.length * 2);
  for (let i = 0; i < samples.length; i++) pcm.writeInt16LE(Math.max(-32768, Math.min(32767, Math.round(samples[i] * gain))), i * 2);
  const header = Buffer.alloc(44);
  header.write('RIFF', 0); header.writeUInt32LE(36 + pcm.length, 4); header.write('WAVE', 8);
  header.write('fmt ', 12); header.writeUInt32LE(16, 16); header.writeUInt16LE(1, 20); header.writeUInt16LE(2, 22);
  header.writeUInt32LE(SR, 24); header.writeUInt32LE(SR * 4, 28); header.writeUInt16LE(4, 32); header.writeUInt16LE(16, 34);
  header.write('data', 36); header.writeUInt32LE(pcm.length, 40);
  fs.writeFileSync(file, Buffer.concat([header, pcm]));
}

/** 用 loudnorm 量一次响度和真峰值。 */
function measure(file) {
  const r = ff(['-hide_banner', '-nostats', '-i', file, '-af', 'loudnorm=print_format=json', '-f', 'null', '-'], {encoding: 'utf8'});
  return JSON.parse(r.stderr.match(/\{[^{}]*"input_i"[^{}]*\}/)[0]);
}

const sfx = decode(video);
const frames = sfx.length / 2;
const seconds = frames / SR;

// 音乐：跳过开头安静的前奏，从第一次接近正常响度的地方开始
const full = decode(music);
const win = SR / 20;
const loud = [];
for (let f = 0; f + win <= full.length / 2; f += win) {
  let s = 0;
  for (let j = f; j < f + win; j++) { const v = (full[2 * j] + full[2 * j + 1]) / 2; s += v * v; }
  loud.push(10 * Math.log10(s / win / 32768 / 32768 + 1e-12));
}
const median = [...loud].sort((a, b) => a - b)[Math.floor(loud.length / 2)];
const startFrame = Math.max(0, loud.findIndex((d) => d > median - 6) - 4) * win;
const m = full.subarray(startFrame * 2, (startFrame + frames) * 2);
if (m.length / 2 < frames) console.warn(`! 音乐只剩 ${(m.length / 2 / SR).toFixed(1)}s，不够 ${seconds.toFixed(1)}s`);

// 音乐基准音量：用到的这段 RMS 拉到 -24 dBFS
let ms = 0;
for (let i = 0; i < m.length; i++) ms += m[i] * m[i];
const musicGain = db2(-24 - 10 * Math.log10(ms / m.length / 32768 / 32768));

// 音效包络：10ms 一格，超过 -55 dBFS 算在响；提前 60ms 开始压，响完约 300ms 内回来
const hop = SR / 100;
const active = [];
for (let f = 0; f < frames; f += hop) {
  let s = 0;
  const end = Math.min(frames, f + hop);
  for (let j = f; j < end; j++) { const v = (sfx[2 * j] + sfx[2 * j + 1]) / 2; s += v * v; }
  active.push(10 * Math.log10(s / (end - f) / 32768 / 32768 + 1e-12) > -55);
}
const DUCK = db2(-7);
const duck = [];
let g = 1;
for (let k = 0; k < active.length; k++) {
  const t = active.slice(k, k + 7).some(Boolean) ? DUCK : 1;
  g += (t - g) * (t < g ? 0.5 : 0.035);
  duck.push(g);
}

// 合成：音效 +12 dB，音乐按包络压低；开头 0.4s 淡入，最后 2.7s 淡出（落在结尾页上）
const SFX_GAIN = db2(12);
const mix = new Float32Array(frames * 2);
let peak = 0;
for (let j = 0; j < frames; j++) {
  const t = j / SR;
  const fade = Math.min(1, t / 0.4, Math.max(0, (seconds - t) / 2.7));
  const mg = musicGain * duck[Math.min(duck.length - 1, Math.floor(j / hop))] * fade;
  for (let c = 0; c < 2; c++) {
    const v = sfx[2 * j + c] * SFX_GAIN + (2 * j + c < m.length ? m[2 * j + c] * mg : 0);
    mix[2 * j + c] = v;
    peak = Math.max(peak, Math.abs(v));
  }
}

const wav = out.replace(/\.mp4$/, '.wav');

// 1) 先量一次响度，算出拉到 -16 LUFS 要整体乘多少
const s0 = Math.min(1, (32767 * db2(-1)) / peak);
writeWav(wav, mix, s0);
const before = measure(wav);
const G = s0 * db2(-16 - Number(before.input_i));

// 2) 前瞻限幅：2.5ms 一块，乘上 G 后峰值超过 -1.5 dBFS 的块压下去，提前两块开始压，约 80ms 放回
const CEIL = 32767 * db2(-1.5);
const B = 120;
const blocks = Math.ceil(frames / B);
const want = new Float32Array(blocks);
for (let b = 0; b < blocks; b++) {
  let p = 0;
  for (let j = b * B; j < Math.min(frames, (b + 1) * B); j++) p = Math.max(p, Math.abs(mix[2 * j]), Math.abs(mix[2 * j + 1]));
  want[b] = Math.min(1, CEIL / (p * G + 1e-9));
}
const gr = new Float32Array(blocks);
const release = 1 - Math.exp(-B / (SR * 0.08));
let cur = 1;
for (let b = 0; b < blocks; b++) {
  const ahead = Math.min(want[b], want[b + 1] ?? 1, want[b + 2] ?? 1);
  cur = ahead < cur ? ahead : cur + (ahead - cur) * release;
  gr[b] = cur;
}
for (let j = 0; j < frames; j++) {
  const b = Math.min(blocks - 1, Math.floor(j / B));
  const next = gr[Math.min(blocks - 1, b + 1)];
  const k = Math.min(gr[b], gr[b] + (next - gr[b]) * ((j % B) / B));
  mix[2 * j] *= k;
  mix[2 * j + 1] *= k;
}
writeWav(wav, mix, G);
const after = measure(wav);

// 3) 画面原样拷贝，换上新音轨
const r = ff(['-v', 'error', '-y', '-i', video, '-i', wav, '-map', '0:v', '-map', '1:a', '-c:v', 'copy',
  '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', out], {encoding: 'utf8'});
fs.rmSync(wav);
if (r.status !== 0) throw new Error(r.stderr);
console.log(`${path.basename(out)}：音乐从 ${(startFrame / SR).toFixed(1)}s 起，响度 ${after.input_i} LUFS，真峰值 ${after.input_tp} dBTP`);
