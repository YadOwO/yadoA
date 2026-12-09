import React from 'react';
import {C, HEIGHT, WIDTH} from '../theme';
import type {Pulse} from '../haptics';
import {roughArc} from '../rough';

/** 一下震动的震动纹：约 0.12 秒画出来，再用 0.3 秒淡掉。 */
const DRAW = 0.12;
const HOLD = 0.06;
const FADE = 0.3;
/** 弧线离画面边缘至少留这么多。 */
const EDGE = 16;

/**
 * 手机两侧的手绘墨线震动纹，像漫画里表示「在震」的几道弧线。
 *
 * 强度决定条数（1~3 条）、弧长和粗细；持续的纹理（笔尖、撕纸）是两道短弧，每 50ms 重新抖一次，像墨线在微微颤。
 * 手机推近、两侧没有空地时，弧线往里收、压在手机上，下面垫一层纸色描边保证看得清。
 */
export const HapticMarks: React.FC<{pulses: Pulse[]; t: number; leftX: number; rightX: number; y: number}> = ({pulses, t, leftX, rightX, y}) => {
  const paths: {d: string; width: number; opacity: number; dash?: number; key: string}[] = [];

  /** 一侧弧线的圆心：弧线默认从手机边缘往外长，外面放不下时整体往里挪。 */
  const center = (side: -1 | 1, outer: number, inset: number) =>
    side === 1 ? Math.min(rightX - inset, WIDTH - EDGE - outer) : Math.max(leftX + inset, EDGE + outer);

  pulses.forEach((p, index) => {
    const a = t - p.time;
    if (a < 0) return;
    if (p.duration) {
      if (a > p.duration + FADE) return;
      const opacity = (a < p.duration ? Math.min(1, a / 0.06) : 1 - (a - p.duration) / FADE) * 0.85;
      const boil = Math.floor(a / 0.05);
      for (const side of [-1, 1] as const) {
        const outer = 26 + 15 + p.intensity * 8 + 3;
        const cx = center(side, outer, 30);
        for (let i = 0; i < 2; i++) {
          const r = 26 + i * 15 + p.intensity * 8;
          const th = ((14 + p.intensity * 18) * Math.PI) / 180;
          const base = side === 1 ? 0 : Math.PI;
          paths.push({
            key: `${index}-${side}-${i}`,
            d: roughArc(cx, y, r, base - th, base + th, index * 131 + i * 17 + boil * 7 + (side === 1 ? 3 : 0), 2.4),
            width: 2.2 + p.intensity * 2,
            opacity,
          });
        }
      }
      return;
    }
    if (a > DRAW + HOLD + FADE) return;
    const draw = Math.min(1, a / DRAW);
    const opacity = a < DRAW + HOLD ? 1 : 1 - (a - DRAW - HOLD) / FADE;
    const count = p.intensity < 0.4 ? 1 : p.intensity < 0.75 ? 2 : 3;
    const drift = a * 34;
    for (const side of [-1, 1] as const) {
      const outer = 30 + (count - 1) * 17 + p.intensity * 10 + 34 * (DRAW + HOLD + FADE) + 4;
      const cx = center(side, outer, 34);
      for (let i = 0; i < count; i++) {
        const r = 30 + i * 17 + p.intensity * 10 + drift;
        const th = ((20 + p.intensity * 30) * Math.PI) / 180;
        const base = side === 1 ? 0 : Math.PI;
        paths.push({
          key: `${index}-${side}-${i}`,
          d: roughArc(cx, y, r, base - th, base + th, index * 97 + i * 13 + (side === 1 ? 5 : 0)),
          width: 2.6 + p.intensity * 3.4 - i * 0.6,
          opacity,
          dash: 1 - draw,
        });
      }
    }
  });
  if (paths.length === 0) return null;
  return (
    <svg width={WIDTH} height={HEIGHT} style={{position: 'absolute', left: 0, top: 0, overflow: 'visible', pointerEvents: 'none'}}>
      {paths.map((p) => (
        <g key={p.key} opacity={p.opacity}>
          <path d={p.d} pathLength={1} strokeDasharray={1} strokeDashoffset={p.dash ?? 0} stroke={C.paper} strokeWidth={p.width + 7} strokeLinecap="round" fill="none" opacity={0.85} />
          <path d={p.d} pathLength={1} strokeDasharray={1} strokeDashoffset={p.dash ?? 0} stroke={C.ink} strokeWidth={p.width} strokeLinecap="round" fill="none" />
        </g>
      ))}
    </svg>
  );
};
