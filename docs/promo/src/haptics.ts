// 把 App 记下的触感事件展开成画面上的「震动纹」和音效。
//
// 强度（0~1）决定震动纹的条数、长短和粗细；同一个触感在 App 里是几下（success 两下、error 三下），这里也展开成几下。
// Core Haptics 编排按各自的含义展开：签到点数每跳一下一个嗒，落定一下重的；引导里的笔尖、划线、撕纸是持续的纹理。

export type TouchPhase = 'began' | 'moved' | 'ended';

/** sync.mjs 输出的事件，time 是视频内秒数。 */
export type TimelineEvent =
  | {time: number; type: 'haptic'; name: string}
  | {time: number; type: 'core'; name: string; [key: string]: unknown}
  | {time: number; type: 'touch'; phase: TouchPhase; id: number; x: number; y: number};

/** 一下震动：duration 有值时是一段持续的纹理（笔尖、撕纸）。 */
export type Pulse = {time: number; intensity: number; duration?: number};

/** 一个音效：sfx 是 public/sfx/<名>.wav；duration 有值时裁到这么长（循环素材用）。 */
export type SoundCue = {time: number; sfx: string; volume?: number; duration?: number};

const HAPTIC: Record<string, {intensity: number; repeat?: number; gap?: number}> = {
  selection: {intensity: 0.3},
  press: {intensity: 0.4},
  tap: {intensity: 0.45},
  dismiss: {intensity: 0.35},
  commit: {intensity: 0.5},
  restore: {intensity: 0.4},
  success: {intensity: 0.6, repeat: 2, gap: 0.085},
  warning: {intensity: 0.6, repeat: 2, gap: 0.12},
  error: {intensity: 0.8, repeat: 3, gap: 0.09},
  destructive: {intensity: 0.7},
  begin: {intensity: 0.7},
  landing: {intensity: 1},
};

const num = (v: unknown, fallback: number) => (typeof v === 'number' && Number.isFinite(v) ? v : fallback);

function appHaptic(name: string, t: number): {pulses: Pulse[]; sounds: SoundCue[]} {
  const h = HAPTIC[name] ?? {intensity: 0.4};
  const pulses: Pulse[] = [];
  for (let i = 0; i < (h.repeat ?? 1); i++) pulses.push({time: t + i * (h.gap ?? 0), intensity: h.intensity});
  return {pulses, sounds: [{time: t, sfx: HAPTIC[name] ? name : 'tap'}]};
}

function core(e: Extract<TimelineEvent, {type: 'core'}>): {pulses: Pulse[]; sounds: SoundCue[]} {
  const t = e.time;
  const method = e.name.split('.').pop() ?? '';
  const pulses: Pulse[] = [];
  const sounds: SoundCue[] = [];
  const ticks = (times: number[], intensity = 0.25, sfx = 'roll-tick') => {
    for (const at of times) {
      pulses.push({time: t + at, intensity});
      sounds.push({time: t + at, sfx});
    }
  };
  const texture = (duration: number, intensity: number, sfx: string, volume = 1) => {
    pulses.push({time: t, intensity, duration});
    sounds.push({time: t, sfx, duration, volume});
  };
  const heavy = (intensity: number, sfx: string, rebound?: number) => {
    pulses.push({time: t, intensity});
    if (rebound) pulses.push({time: t + rebound, intensity: intensity * 0.45});
    sounds.push({time: t, sfx});
  };

  switch (e.name) {
    case 'checkin.roll': {
      if (Array.isArray(e.times)) {
        ticks((e.times as number[]).filter((x) => typeof x === 'number'));
      } else {
        const steps = Math.max(1, Math.round(num(e.steps, 10)));
        const duration = num(e.duration, 0.9);
        ticks(Array.from({length: steps}, (_, k) => (k * duration) / steps));
      }
      break;
    }
    case 'checkin.landing':
      heavy(e.isBonus ? 1 : 0.85, 'checkin-landing', e.isBonus ? 0.16 : undefined);
      if (e.isBonus) sounds.push({time: t + 0.05, sfx: 'sparkle'});
      break;
    case 'checkin.charge':
      texture(num(e.duration, 0.8), 0.5, 'pen', 0.7);
      break;
    case 'checkin.burst':
    case 'checkin.seal':
      heavy(0.95, 'landing', 0.16);
      break;
    case 'onboarding.pen':
    case 'sprout.line':
      texture(num(e.duration, 0.6), 0.3, 'pen');
      break;
    case 'onboarding.landing':
    case 'sprout.bean':
    case 'sprout.beanAppearance':
      heavy(1, 'bean', num(e.rebound, 0.16));
      break;
    case 'onboarding.strike':
      texture(num(e.duration, 0.22), 0.55, 'strike');
      break;
    case 'onboarding.tear':
      texture(num(e.duration, 0.8), 0.6, 'tear');
      break;
    case 'onboarding.ripple': {
      const count = Math.max(1, Math.round(num(e.count, 3)));
      const interval = num(e.interval, 0.08);
      ticks(Array.from({length: count}, (_, k) => k * interval), 0.3, 'selection');
      break;
    }
    default: {
      // 其余按方法名落到最接近的 AppHaptic：tick → commit，slap → begin，nudge → tap ……
      const alias: Record<string, string> = {tick: 'commit', slap: 'begin', nudge: 'tap', selection: 'selection', success: 'success', tap: 'tap'};
      return appHaptic(alias[method] ?? 'tap', t);
    }
  }
  return {pulses, sounds};
}

/** 把一段里的事件展开成震动和音效（时间不变）。 */
export function expandEvents(events: TimelineEvent[]): {pulses: Pulse[]; sounds: SoundCue[]} {
  const pulses: Pulse[] = [];
  const sounds: SoundCue[] = [];
  for (const e of events) {
    const r = e.type === 'haptic' ? appHaptic(e.name, e.time) : e.type === 'core' ? core(e) : null;
    if (r) {
      pulses.push(...r.pulses);
      sounds.push(...r.sounds);
    }
  }
  return {pulses, sounds};
}

/** 一根手指从按下到抬起的轨迹。 */
export type Stroke = {id: number; points: {time: number; x: number; y: number}[]; start: number; end: number | null};

/** 把触摸事件按手指分成一条条轨迹。 */
export function strokes(events: TimelineEvent[]): Stroke[] {
  const open = new Map<number, Stroke>();
  const done: Stroke[] = [];
  for (const e of events) {
    if (e.type !== 'touch') continue;
    if (e.phase === 'began') {
      const prev = open.get(e.id);
      if (prev) done.push(prev);
      open.set(e.id, {id: e.id, points: [{time: e.time, x: e.x, y: e.y}], start: e.time, end: null});
    } else {
      const s = open.get(e.id) ?? {id: e.id, points: [], start: e.time, end: null};
      s.points.push({time: e.time, x: e.x, y: e.y});
      if (e.phase === 'ended') {
        s.end = e.time;
        done.push(s);
        open.delete(e.id);
      } else {
        open.set(e.id, s);
      }
    }
  }
  return [...done, ...open.values()].sort((a, b) => a.start - b.start);
}

/** 轨迹在 t 时刻的位置（线性插值）。 */
export function positionAt(s: Stroke, t: number): {x: number; y: number} {
  const p = s.points;
  if (t <= p[0].time) return p[0];
  for (let i = 1; i < p.length; i++) {
    if (t <= p[i].time) {
      const a = p[i - 1], b = p[i];
      const k = b.time === a.time ? 1 : (t - a.time) / (b.time - a.time);
      return {x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k};
    }
  }
  return p[p.length - 1];
}
