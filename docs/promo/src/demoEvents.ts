// 还没有录屏时，占位静帧上用的示意事件（段内秒数），只为了在预览里看到手指、震动纹和音效的样子。
// 有了真的录屏和 timeline.json 以后这里就不用了。
import type {SceneName} from './timeline';
import type {TimelineEvent} from './haptics';

const tap = (id: number, t: number, x: number, y: number, hold = 0.12): TimelineEvent[] => [
  {time: t, type: 'touch', phase: 'began', id, x, y},
  {time: t + hold, type: 'touch', phase: 'ended', id, x, y},
];

const drag = (id: number, t0: number, t1: number, from: [number, number], to: [number, number], steps = 12): TimelineEvent[] => {
  const out: TimelineEvent[] = [{time: t0, type: 'touch', phase: 'began', id, x: from[0], y: from[1]}];
  for (let i = 1; i <= steps; i++) {
    const k = i / steps;
    const e = k < 0.5 ? 2 * k * k : 1 - Math.pow(-2 * k + 2, 2) / 2;
    out.push({time: t0 + (t1 - t0) * k, type: 'touch', phase: i === steps ? 'ended' : 'moved', id,
      x: from[0] + (to[0] - from[0]) * e, y: from[1] + (to[1] - from[1]) * e});
  }
  return out;
};

export const DEMO_EVENTS: Record<SceneName, TimelineEvent[]> = {
  delete: [
    {time: 0.45, type: 'haptic', name: 'destructive'},
    ...drag(1, 1.0, 1.4, [360, 430], [140, 430]),
    ...tap(2, 1.8, 380, 430),
    ...tap(3, 2.4, 220, 560),
    {time: 2.55, type: 'haptic', name: 'destructive'},
  ],
  voice: [
    {time: 0.5, type: 'haptic', name: 'success'},
    {time: 1.0, type: 'touch', phase: 'began', id: 1, x: 220, y: 905},
    {time: 1.0, type: 'haptic', name: 'begin'},
    {time: 2.0, type: 'touch', phase: 'moved', id: 1, x: 222, y: 900},
    {time: 3.0, type: 'touch', phase: 'ended', id: 1, x: 222, y: 900},
    {time: 3.0, type: 'haptic', name: 'commit'},
    {time: 4.1, type: 'haptic', name: 'success'},
  ],
  onboarding: [
    {time: 0.05, type: 'core', name: 'onboarding.pen', duration: 0.4},
    {time: 0.55, type: 'core', name: 'onboarding.landing', rebound: 0.16},
  ],
  edit: [
    ...tap(1, 0.5, 220, 430),
    ...tap(2, 1.3, 390, 75),
    ...tap(3, 2.3, 400, 75),
    {time: 2.4, type: 'haptic', name: 'success'},
  ],
  month: [
    ...drag(1, 0.4, 1.6, [220, 260], [220, 700], 20),
    {time: 1.2, type: 'haptic', name: 'selection'},
  ],
  // 点趋势图上三天，再点分类占比的三个扇区：每换一个点震一下
  chart: [
    ...[[110, 330], [210, 300], [320, 345]].flatMap(([x, y], i) => [
      ...tap(i + 1, 0.4 + i * 0.55, x, y),
      {time: 0.4 + i * 0.55, type: 'haptic', name: 'selection'} as TimelineEvent,
    ]),
    ...tap(4, 2.3, 220, 640),
    ...[[150, 560], [300, 600], [200, 720]].flatMap(([x, y], i) => [
      ...tap(i + 5, 3.0 + i * 0.6, x, y),
      {time: 3.0 + i * 0.6, type: 'haptic', name: 'selection'} as TimelineEvent,
    ]),
  ],
  checkin: [
    ...tap(1, 0.4, 220, 260),
    {time: 0.4, type: 'haptic', name: 'press'},
    {time: 0.8, type: 'core', name: 'checkin.roll', steps: 12, duration: 0.9},
    {time: 1.75, type: 'core', name: 'checkin.landing', isBonus: true},
  ],
};
