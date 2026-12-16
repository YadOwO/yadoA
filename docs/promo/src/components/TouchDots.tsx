import React from 'react';
import type {Stroke} from '../haptics';
import {positionAt} from '../haptics';

/** 圆点半径（pt）。 */
const R = 21;
/** 按下时从大缩到正常的时长。 */
const PRESS = 0.12;
/** 抬起后淡出的时长。 */
const RELEASE = 0.25;
/** 拖动尾迹的长度（秒）。 */
const TRAIL = 0.18;

/**
 * 手指圆点：墨色半透明，按下时一缩，拖动时留一小段尾迹，抬起后放大淡出。
 * 坐标是屏幕上的 pt，u 是画面像素 / pt。
 */
export const TouchDots: React.FC<{strokes: Stroke[]; t: number; u: number}> = ({strokes, t, u}) => {
  const items: React.ReactNode[] = [];
  strokes.forEach((s, index) => {
    if (t < s.start) return;
    const end = s.end ?? Infinity;
    if (t > end + RELEASE) return;
    const held = Math.min(t, end);
    const p = positionAt(s, held);
    const age = t - s.start;
    const pressScale = age < PRESS ? 1.35 - 0.35 * (age / PRESS) : 1;
    const released = t > end ? (t - end) / RELEASE : 0;
    const scale = pressScale * (1 + released * 0.3);
    const opacity = Math.min(1, age / 0.05) * (1 - released);

    // 尾迹：最近 TRAIL 秒的位置
    const trail: string[] = [];
    for (let k = 8; k >= 0; k--) {
      const tt = held - (TRAIL * k) / 8;
      if (tt < s.start) continue;
      const q = positionAt(s, tt);
      trail.push(`${(q.x * u).toFixed(1)},${(q.y * u).toFixed(1)}`);
    }
    items.push(
      <g key={index} opacity={opacity}>
        {trail.length > 1 && (
          <polyline points={trail.join(' ')} fill="none" stroke="rgba(23,24,26,.12)" strokeWidth={R * 1.3 * u} strokeLinecap="round" strokeLinejoin="round" />
        )}
        <circle cx={p.x * u} cy={p.y * u} r={R * scale * u} fill="rgba(23,24,26,.16)" stroke="rgba(23,24,26,.38)" strokeWidth={2 * u} />
      </g>,
    );
  });
  if (items.length === 0) return null;
  return (
    <svg style={{position: 'absolute', left: 0, top: 0, width: '100%', height: '100%', overflow: 'visible', pointerEvents: 'none'}}>
      {items}
    </svg>
  );
};
