import React from 'react';
import {useCurrentFrame} from 'remotion';
import {C, CAPTION_TOP, FONT, FPS, WIDTH} from '../theme';
import type {Lang} from '../timeline';
import {rulePath} from '../rough';

const clamp01 = (v: number) => Math.max(0, Math.min(1, v));
const easeOut = (k: number) => 1 - Math.pow(1 - clamp01(k), 3);

export const serif = (lang: Lang) => (lang === 'zh' ? FONT.serifZh : FONT.serifEn);

/** 字号按长度收一收，长句不至于撑出画面。 */
function titleSize(text: string, lang: Lang): number {
  if (lang === 'zh') return text.length > 12 ? 80 : text.length > 8 ? 84 : 92;
  return text.length > 26 ? 66 : 74;
}

/** 中文长标题在逗号后断成两行，免得最后一个字单独掉到下一行；英文交给浏览器均衡换行。 */
function titleLines(text: string, lang: Lang): string[] {
  if (lang !== 'zh' || text.length <= 11) return [text];
  const i = text.indexOf('，');
  return i > 0 && i < text.length - 1 ? [text.slice(0, i + 1), text.slice(i + 1)] : [text];
}

/** 一条手绘的红色短线，0.3 秒画出来。 */
export const RedRule: React.FC<{width: number; delay: number; seed: number; style?: React.CSSProperties}> = ({width, delay, seed, style}) => {
  const t = useCurrentFrame() / FPS;
  const draw = easeOut((t - delay) / 0.3);
  return (
    <svg width={width} height={14} viewBox={`0 0 ${width} 14`} style={{overflow: 'visible', display: 'block', ...style}}>
      <path d={rulePath(width, seed, 1.6, 7, 18)} pathLength={1} strokeDasharray={1} strokeDashoffset={1 - draw} stroke={C.red} strokeWidth={7} strokeLinecap="round" fill="none" />
    </svg>
  );
};

/**
 * 顶部字幕：主标题（宋体/New York）加一行小字。下面垫一层纸色渐变，手机推近时字幕仍然清楚。
 * key 变化时重新播放进场（功能快切换标题时用）。
 */
export const Caption: React.FC<{title: string; sub?: string; lang: Lang; enterAt?: number}> = ({title, sub, lang, enterAt = 0}) => {
  const t = useCurrentFrame() / FPS - enterAt;
  const k = easeOut(t / 0.3);
  const size = titleSize(title, lang);
  return (
    <>
      <div style={{position: 'absolute', left: 0, top: 0, width: WIDTH, height: 470,
        background: 'linear-gradient(180deg, rgba(242,239,231,1) 0%, rgba(242,239,231,.97) 62%, rgba(242,239,231,0) 100%)'}} />
      <div style={{position: 'absolute', left: 60, right: 60, top: CAPTION_TOP, textAlign: 'center', opacity: k, transform: `translateY(${(1 - k) * 18}px)`}}>
        <div style={{fontFamily: serif(lang), fontWeight: lang === 'zh' ? 700 : 600, fontSize: size, lineHeight: lang === 'zh' ? 1.16 : 1.06,
          letterSpacing: lang === 'zh' ? '.01em' : '-.012em', color: C.ink, textWrap: 'balance'} as React.CSSProperties}>
          {titleLines(title, lang).map((line) => <div key={line}>{line}</div>)}
        </div>
        <RedRule width={110} delay={enterAt + 0.18} seed={title.length * 31} style={{margin: '26px auto 0'}} />
        {sub && (
          <div style={{marginTop: 22, fontFamily: FONT.sans, fontWeight: 500, fontSize: 36, lineHeight: 1.45, color: C.pencil, textWrap: 'balance'} as React.CSSProperties}>{sub}</div>
        )}
      </div>
    </>
  );
};

/** 右上角「打开声音」小标签，喇叭的声波一圈圈动。 */
export const SoundOn: React.FC<{text: string}> = ({text}) => {
  const t = useCurrentFrame() / FPS;
  const k = easeOut((t - 0.1) / 0.25);
  const wave = (i: number) => 0.35 + 0.65 * Math.max(0, Math.sin(t * 6 - i * 0.9));
  return (
    <div style={{position: 'absolute', right: 44, top: 64, display: 'flex', alignItems: 'center', gap: 14, height: 72, padding: '0 30px 0 22px',
      borderRadius: 36, background: C.surface, boxShadow: '0 18px 30px -18px rgba(60,40,20,.45)', fontFamily: FONT.sans, fontWeight: 600,
      fontSize: 32, color: C.ink, opacity: k, transform: `scale(${0.92 + 0.08 * k})`, transformOrigin: 'right center'}}>
      <svg width={40} height={40} viewBox="0 0 24 24" fill="none" stroke={C.ink} strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
        <path d="M4 9.5h3.2L12 5.5v13l-4.8-4H4z" fill={C.ink} />
        <path d="M15.2 9.2c.9.8 1.4 1.8 1.4 2.8s-.5 2-1.4 2.8" opacity={wave(0)} stroke={C.red} />
        <path d="M17.8 6.6c1.6 1.4 2.5 3.3 2.5 5.4s-.9 4-2.5 5.4" opacity={wave(1)} stroke={C.red} />
      </svg>
      {text}
    </div>
  );
};
