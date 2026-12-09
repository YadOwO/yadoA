import React from 'react';
import {Img, OffthreadVideo, staticFile, useCurrentFrame} from 'remotion';
import {BEZEL, C, FPS, PHONE, SCREEN, WIDTH} from '../theme';
import type {Zoom} from '../timeline';
import type {Pulse, Stroke} from '../haptics';
import {positionAt} from '../haptics';
import {HapticMarks} from './HapticMarks';
import {TouchDots} from './TouchDots';

export type PhoneContent =
  | {type: 'video'; src: string; inSeconds: number; rate: number}
  | {type: 'image'; src: string};

const OUTER = {w: SCREEN.w + BEZEL * 2, h: SCREEN.h + BEZEL * 2};
const CENTER: Zoom = {at: 0, x: SCREEN.w / 2, y: SCREEN.h / 2, scale: 1};

const easeInOut = (k: number) => (k < 0.5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2);

/** 推镜关键帧在 t 时刻的值：关键帧之间三次缓动，首尾之外保持。 */
function cameraAt(zoom: Zoom[] | undefined, t: number): Zoom {
  if (!zoom || zoom.length === 0) return CENTER;
  if (t <= zoom[0].at) return zoom[0];
  for (let i = 1; i < zoom.length; i++) {
    const a = zoom[i - 1], b = zoom[i];
    if (t <= b.at) {
      const k = easeInOut(b.at === a.at ? 1 : (t - a.at) / (b.at - a.at));
      return {at: t, x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k, scale: a.scale + (b.scale - a.scale) * k};
    }
  }
  return zoom[zoom.length - 1];
}

/** 每一下震动让手机本身轻轻抖一下（强度越大抖得越多），约 0.14 秒。 */
function shakeAt(pulses: Pulse[], t: number): number {
  let dx = 0;
  for (const p of pulses) {
    const a = t - p.time;
    const life = p.duration ? p.duration : 0.14;
    if (a < 0 || a > life) continue;
    const amp = p.duration ? p.intensity * 1.2 : p.intensity * 4;
    dx += amp * Math.sin(2 * Math.PI * 34 * a) * (p.duration ? 1 : 1 - a / life);
  }
  return dx;
}

/**
 * 手机：外框、屏幕里的录屏或静帧、手指圆点，以及两侧的震动纹。
 *
 * 所有尺寸都按「画面像素 / pt」直接算出来，不用 CSS 缩放，放大推镜时画面仍然清晰。
 */
export const PhoneStage: React.FC<{
  content: PhoneContent;
  zoom?: Zoom[];
  pulses?: Pulse[];
  strokes?: Stroke[];
}> = ({content, zoom, pulses = [], strokes = []}) => {
  const frame = useCurrentFrame();
  const t = frame / FPS;
  const cam = cameraAt(zoom, t);
  const u = PHONE.scale * cam.scale;
  const fx = BEZEL + cam.x, fy = BEZEL + cam.y;
  const x0 = PHONE.cx - fx * u + shakeAt(pulses, t);
  const y0 = PHONE.cy - fy * u;
  const pw = OUTER.w * u, ph = OUTER.h * u;

  // 震动纹的高度：跟着最近 1.2 秒里按过的位置走，没有就放在手机可见部分的中间
  let anchor: number | null = null;
  for (const s of strokes) {
    if (s.start <= t && t <= (s.end ?? Infinity) + 1.2) anchor = y0 + (BEZEL + positionAt(s, Math.min(t, s.end ?? t)).y) * u;
  }
  const visibleMid = (Math.max(y0, 470) + Math.min(y0 + ph, 1880)) / 2;
  const markY = Math.max(560, Math.min(1800, anchor ?? visibleMid));
  const leftX = Math.max(46, x0 - 14);
  const rightX = Math.min(WIDTH - 46, x0 + pw + 14);

  const shadow = `0 ${46 * u / 1.4}px ${70 * u / 1.4}px ${-26 * u / 1.4}px rgba(60, 40, 20, .45), 0 ${18 * u / 1.4}px ${28 * u / 1.4}px ${-14 * u / 1.4}px rgba(60, 40, 20, .35)`;

  return (
    <>
      <div
        style={{
          position: 'absolute', left: x0, top: y0, width: pw, height: ph, borderRadius: 78 * u, padding: BEZEL * u,
          background: 'linear-gradient(150deg, #4a4b50 0%, #1a1b1e 22%, #0d0d0f 60%, #2a2b2f 100%)',
          boxShadow: `inset 0 0 0 ${1.5 * u}px #77787d, inset 0 0 0 ${4 * u}px #1d1e21, ${shadow}`,
          boxSizing: 'border-box',
        }}
      >
        <div style={{width: SCREEN.w * u, height: SCREEN.h * u, borderRadius: 65 * u, overflow: 'hidden', position: 'relative', background: C.paper}}>
          {content.type === 'video' ? (
            <OffthreadVideo
              src={staticFile(content.src)}
              trimBefore={Math.max(0, Math.round(content.inSeconds * FPS))}
              playbackRate={content.rate}
              muted
              style={{position: 'absolute', left: 0, top: 0, width: SCREEN.w * u, height: SCREEN.h * u}}
            />
          ) : (
            <Img src={staticFile(content.src)} style={{position: 'absolute', left: 0, top: 0, width: SCREEN.w * u, height: SCREEN.h * u}} />
          )}
          <TouchDots strokes={strokes} t={t} u={u} />
          <div style={{position: 'absolute', top: 11 * u, left: '50%', width: 126 * u, height: 37 * u, marginLeft: -63 * u, background: '#000', borderRadius: 20 * u}} />
        </div>
      </div>
      <HapticMarks pulses={pulses} t={t} leftX={leftX} rightX={rightX} y={markY} />
    </>
  );
};
